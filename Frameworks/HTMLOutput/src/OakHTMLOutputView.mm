#import "OakHTMLOutputView.h"
#import "browser/HOStatusBar.h"
#import "helpers/HOJSBridge.h"
#import "helpers/HOJavaScript.h"
#import "helpers/add_to_buffer.h"
#import <OakFoundation/OakFoundation.h>
#import <OakFoundation/NSString Additions.h>
#import <OakAppKit/NSAlert Additions.h>
#import <OakSystem/process.h>

// Command output is written into a local page (resources/HTMLOutputShell.html) with document.write(),
// as it arrives: the HTML parser sees the output as it would a slowly loading page, and as the page
// is a file: page, the output can use file: URLs (style sheets, scripts and images of bundles).

@interface HOStatusBar (BusyAndProgressProperties) <HOJSBridgeDelegate>
@end

@interface OakHTMLOutputView ()
@property (nonatomic, getter = isRunningCommand, readwrite) BOOL runningCommand;
@property (nonatomic, getter = isVisible) BOOL visible;
@property (nonatomic) std::map<std::string, std::string> environment;
@property (nonatomic) HOJSBridge* bridge;
@end

@implementation OakHTMLOutputView
{
	NSString* _processName;
	pid_t _processIdentifier;
	id _command;               // While running: the OakCommand writing the output

	NSUInteger _outputSerial;  // Changes when output stops: late callbacks for earlier output compare it
	WKNavigation* _shellNavigation;
	BOOL _documentIsOpen;      // Between document.open() and document.close()
	BOOL _writeInProgress;
	BOOL _outputIsComplete;
	BOOL _autoScrolls;
	NSMutableString* _pendingOutput;
	NSMutableString* _source;  // For View Source
}

+ (NSSet*)keyPathsForValuesAffectingMainFrameTitle
{
	return [NSSet setWithObjects:@"webView.title", nil];
}

+ (NSURL*)shellURL
{
	return [[NSBundle bundleForClass:self] URLForResource:@"HTMLOutputShell" withExtension:@"html"];
}

- (instancetype)initWithFrame:(NSRect)aRect
{
	HOJSBridge* bridge = [HOJSBridge new];
	WKWebViewConfiguration* configuration = [self.class webViewConfiguration];
	[HOJSBridge addToConfiguration:configuration bridge:bridge];

	if(self = [super initWithFrame:aRect configuration:configuration])
	{
		_reusable       = YES;
		_bridge         = bridge;
		_bridge.webView  = self.webView;
		_bridge.delegate = self.statusBar;
		_bridge.enabled  = YES;

		__weak OakHTMLOutputView* weakSelf = self;
		self.webView.sourceProvider = ^NSString*{
			OakHTMLOutputView* view = weakSelf;
			return view && [view.webView.URL isEqual:OakHTMLOutputView.shellURL] ? [view->_source copy] : nil;
		};
	}
	return self;
}

- (void)dealloc
{
	[_bridge cancelAllCommands];
}

- (void)setEnvironment:(std::map<std::string, std::string>)anEnvironment
{
	_environment = anEnvironment;
	_bridge.environment = anEnvironment;
}

- (void)setDisableJavaScriptAPI:(BOOL)flag
{
	_disableJavaScriptAPI = flag;
	_bridge.enabled = !flag;
}

- (void)setRunningCommand:(BOOL)flag
{
	_runningCommand = flag;
	if(!flag)
		_command = nil;
	[self updateBusy];
}

- (BOOL)isBusy
{
	return super.isBusy || _runningCommand;
}

- (void)updateBusy
{
	self.statusBar.busy     = self.isBusy;
	self.statusBar.progress = self.webView.isLoading && !_runningCommand ? self.webView.estimatedProgress : 0;
}

- (NSString*)mainFrameTitle
{
	return OakIsEmptyString(self.webView.title) ? (_processName ?: @"") : self.webView.title;
}

// ===================
// = Loading Content =
// ===================

- (void)loadRequest:(NSURLRequest*)aRequest environment:(std::map<std::string, std::string> const&)anEnvironment autoScrolls:(BOOL)flag
{
	[self stopOutput];
	self.environment       = anEnvironment;
	self.commandIdentifier = [NSURLProtocol propertyForKey:@"commandIdentifier" inRequest:aRequest];

	[self willChangeValueForKey:@"mainFrameTitle"];
	_processName = [NSURLProtocol propertyForKey:@"processName" inRequest:aRequest];
	[self didChangeValueForKey:@"mainFrameTitle"];

	NSFileHandle* fileHandle = [NSURLProtocol propertyForKey:@"fileHandle" inRequest:aRequest];
	if(!fileHandle)
	{
		[self.webView loadRequest:aRequest];
		return;
	}

	_command           = [NSURLProtocol propertyForKey:@"command" inRequest:aRequest];
	_processIdentifier = [[NSURLProtocol propertyForKey:@"processIdentifier" inRequest:aRequest] intValue];
	_autoScrolls       = flag;
	self.runningCommand = YES;

	[self beginOutput];
	[self readOutputFromFileHandle:fileHandle];
}

- (void)setContent:(NSString*)someHTML
{
	if(self.isRunningCommand)
		[self stopOutput];
	[_bridge cancelAllCommands];

	_source = [someHTML mutableCopy];

	// Already showing our page: replace its document, keeping the scroll position
	if([self.webView.URL isEqual:OakHTMLOutputView.shellURL] && !_shellNavigation && !_documentIsOpen)
	{
		NSString* script = [NSString stringWithFormat:@"(function (html) { const x = scrollX, y = scrollY; document.open(); window.HOBrowserInstallListeners && HOBrowserInstallListeners(); document.write(html); document.close(); scrollTo(x, y); })(%@);", HOJavaScriptString(someHTML)];
		[self.webView evaluateJavaScript:script completionHandler:nil];
		return;
	}

	_autoScrolls = NO;
	[self beginOutput];
	[_pendingOutput setString:someHTML];
	_outputIsComplete = YES;
}

// Loads our (empty) page; output is written once it has loaded
- (void)beginOutput
{
	++_outputSerial;
	[_bridge cancelAllCommands];

	_pendingOutput    = [NSMutableString string];
	_source           = _source ?: [NSMutableString string];
	_documentIsOpen   = NO;
	_writeInProgress  = NO;
	_outputIsComplete = NO;
	if(self.isRunningCommand)
		[_source setString:@""];

	_shellNavigation = [self loadFileURL:OakHTMLOutputView.shellURL];
}

- (void)readOutputFromFileHandle:(NSFileHandle*)fileHandle
{
	NSUInteger serial = _outputSerial;
	__weak OakHTMLOutputView* weakSelf = self;
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		std::string buffer; // Incomplete UTF-8 sequences between reads
		char buf[8192];
		ssize_t len;
		while((len = read(fileHandle.fileDescriptor, buf, sizeof(buf))) > 0 || (len == -1 && errno == EINTR))
		{
			if(len == -1)
				continue;

			auto range = add_bytes_to_utf8_buffer(buffer, buf, buf + len, true);
			if(range.first == range.second)
				continue;

			NSString* text = [NSString stringWithCxxString:std::string(range.first, range.second)];
			dispatch_async(dispatch_get_main_queue(), ^{
				[weakSelf didReadOutput:text serial:serial];
			});
		}

		if(len == -1)
			perror("HTMLOutput: read");
		[fileHandle closeFile];

		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf didReadOutput:nil serial:serial];
		});
	});
}

- (void)didReadOutput:(NSString*)text serial:(NSUInteger)serial
{
	if(serial != _outputSerial)
		return;

	if(text)
	{
		[_pendingOutput appendString:text];
		[_source appendString:text];
	}
	else
	{
		_outputIsComplete = YES;
	}
	[self writePendingOutput];
}

// One document.write() at a time, of all output that arrived meanwhile
- (void)writePendingOutput
{
	if(!_documentIsOpen || _writeInProgress)
		return;

	NSUInteger serial = _outputSerial;
	__weak OakHTMLOutputView* weakSelf = self;

	if(_pendingOutput.length)
	{
		NSString* html = HOJavaScriptString(_pendingOutput);
		[_pendingOutput setString:@""];

		// Auto scroll: stay at the bottom if we were at the bottom
		NSString* script = _autoScrolls
			? [NSString stringWithFormat:@"(function (html) { const e = document.scrollingElement; const atBottom = !e || e.scrollTop + innerHeight >= e.scrollHeight - 4; document.write(html); if(atBottom && document.scrollingElement) document.scrollingElement.scrollTop = document.scrollingElement.scrollHeight; })(%@);", html]
			: [NSString stringWithFormat:@"document.write(%@);", html];

		_writeInProgress = YES;
		[self.webView evaluateJavaScript:script completionHandler:^(id, NSError*){
			OakHTMLOutputView* view = weakSelf;
			if(view && view->_outputSerial == serial)
			{
				view->_writeInProgress = NO;
				[view writePendingOutput];
			}
		}];
	}
	else if(_outputIsComplete)
	{
		_documentIsOpen = NO;
		[self.webView evaluateJavaScript:@"document.close();" completionHandler:nil];
		self.runningCommand = NO;
	}
}

// No more output for the current page (the command, if any, keeps running)
- (void)stopOutput
{
	++_outputSerial;
	_shellNavigation = nil;
	_documentIsOpen  = NO;
	_writeInProgress = NO;
	if(self.isRunningCommand)
		self.runningCommand = NO;
}

- (void)stopLoadingWithUserInteraction:(BOOL)askUserFlag completionHandler:(void(^)(BOOL didStop))handler
{
	id command = _command;
	if(!self.isRunningCommand || !command)
		return handler(YES);

	NSAlert* alert = askUserFlag ? [NSAlert tmAlertWithMessageText:[NSString stringWithFormat:@"Stop “%@”?", _processName] informativeText:@"The job that the task is performing will not be completed." buttons:@"Stop", @"Cancel", nil] : nil;

	__weak __block id token = [NSNotificationCenter.defaultCenter addObserverForName:@"OakCommandDidTerminateNotification" object:command queue:nil usingBlock:^(NSNotification* notification){
		if(alert)
			[self.window endSheet:alert.window returnCode:NSAlertFirstButtonReturn];
		handler(YES);
		[NSNotificationCenter.defaultCenter removeObserver:token];
	}];

	if(alert)
	{
		[alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse returnCode){
			if(returnCode == NSAlertFirstButtonReturn) /* "Stop" */
			{
				[self stopCommand];
			}
			else
			{
				handler(NO);
				[NSNotificationCenter.defaultCenter removeObserver:token];
			}
		}];
	}
	else
	{
		[self stopCommand];
	}
}

- (void)stopCommand
{
	if(_processIdentifier)
		oak::kill_process_group_in_background(_processIdentifier);
	[self.webView stopLoading];
}

- (void)close
{
	[self webViewDidClose:self.webView];
}

// =========================
// = Navigation Delegate =
// =========================

- (void)webView:(WKWebView*)webView didStartProvisionalNavigation:(WKNavigation*)navigation
{
	if(navigation != _shellNavigation && _shellNavigation == nil && (_documentIsOpen || self.isRunningCommand))
	{
		// Leaving the output while the command runs: stop it, as loading another page did with WebView
		if(self.isRunningCommand)
			[self stopCommand];
		[self stopOutput];
	}
	[_bridge cancelAllCommands];
}

- (void)webView:(WKWebView*)webView didFinishNavigation:(WKNavigation*)navigation
{
	if(navigation && navigation == _shellNavigation)
	{
		_shellNavigation = nil;
		_documentIsOpen  = YES;
		[webView evaluateJavaScript:@"document.open(); window.HOBrowserInstallListeners && HOBrowserInstallListeners();" completionHandler:nil];
		[self writePendingOutput];
	}
}

- (void)openExternalURL:(NSURL*)url
{
	if(![url.scheme isEqualToString:@"txmt"])
		return [super openExternalURL:url];

	auto projectUUID = _environment.find("TM_PROJECT_UUID");
	if(projectUUID != _environment.end())
		url = [NSURL URLWithString:[url.absoluteString stringByAppendingFormat:@"&project=%@", [NSString stringWithCxxString:projectUUID->second]]];
	[NSApp sendAction:@selector(handleTxMtURL:) to:nil from:url];
}

// ==============
// = Visibility =
// ==============

- (void)viewDidMoveToWindow
{
	[NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowWillCloseNotification object:nil];
	if(self.window)
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowWillClose:) name:NSWindowWillCloseNotification object:self.window];
	self.visible = self.window ? YES : NO;
}

- (void)windowWillClose:(NSNotification*)aNotification
{
	self.visible = NO;
}
@end
