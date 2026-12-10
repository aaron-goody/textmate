#import "HOBrowserView.h"
#import "HOStatusBar.h"
#import <OakAppKit/NSAlert Additions.h>
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <OakFoundation/NSString Additions.h>
#import <io/path.h>

static NSString* const kUserDefaultsDefaultURLProtocolKey = @"defaultURLProtocol";
static NSString* const kBrowserMessageName                = @"HOBrowser";
static void* kWebViewObservationContext                   = &kWebViewObservationContext;

// For every page: report the link under the mouse (status bar) and console messages (system log).
// document.open() removes event listeners: whoever calls it must call HOBrowserInstallListeners() again.
static NSString* const kBrowserUserScript = @R"JS(
(function () {
	const post = (message) => window.webkit.messageHandlers.HOBrowser.postMessage(message);

	for(const level of [ 'log', 'info', 'warn', 'error' ]) {
		const original = console[level];
		console[level] = function (...args) {
			post({ type: 'console', message: args.map(String).join(' ') });
			return original.apply(console, args);
		};
	}

	let statusText = '';
	window.HOBrowserInstallListeners = function () {
		document.addEventListener('mouseover', (event) => {
			const link = event.target.closest ? event.target.closest('a[href]') : null;
			const text = link ? link.href : '';
			if(text !== statusText)
				post({ type: 'status', text: statusText = text });
		}, true);
		window.addEventListener('error', (event) => post({ type: 'console', message: `${event.message} (${event.filename}:${event.lineno})` }));
	};
	HOBrowserInstallListeners();
})();
)JS";

static NSString* EscapeHTML (NSString* str)
{
	return [[[str stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"] stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
}

static BOOL IsProtocolRelativeURL (NSURL* url)
{
	if([url.scheme hasPrefix:@"x-txmt"] && ![url.host isEqualToString:@"job"])
		return YES;

	if([url.scheme isEqualToString:@"file"] && url.host)
	{
		// If host has a dot and does not exist on disk then treat as protocol-relative URL
		if([url.host containsString:@"."] && ![NSFileManager.defaultManager fileExistsAtPath:[@"/" stringByAppendingPathComponent:url.host]])
			return YES;
	}

	return NO;
}

// tm-file:///path is an old alias for file:///path
static NSURL* FileURLForTMFileURL (NSURL* url)
{
	NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
	components.scheme = @"file";
	components.host   = nil;
	return components.URL;
}

// The page to show instead of ‘url’: our not-found page, or a folder’s index.html; nil to show ‘url’
static NSURL* RedirectURLForFileURL (NSURL* url)
{
	char const* path = url.fileSystemRepresentation;

	struct stat buf;
	if(path && stat(path, &buf) == 0)
	{
		if(S_ISREG(buf.st_mode) || S_ISLNK(buf.st_mode))
			return nil;

		if(S_ISDIR(buf.st_mode) && path::exists(path::join(path, "index.html")))
		{
			NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
			components.path = [components.path stringByAppendingPathComponent:@"index.html"];
			return components.URL;
		}
	}

	NSURLComponents* components = [NSURLComponents componentsWithURL:[[NSBundle bundleForClass:[HOBrowserView class]] URLForResource:@"error_not_found" withExtension:@"html"] resolvingAgainstBaseURL:NO];
	components.query = [NSString stringWithFormat:@"path=%@&error=1", [url.path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet]];
	return components.URL;
}

// The user content controller retains its handlers: route messages to the web view’s browser view instead
@interface HOBrowserScriptMessageHandler : NSObject <WKScriptMessageHandler>
@end

@interface HOBrowserView ()
@property (nonatomic, readwrite) HOWebView* webView;
@property (nonatomic, readwrite) HOStatusBar* statusBar;
@property (nonatomic, readwrite) BOOL needsNewWebView;
@property (nonatomic) NSURL* allowedFileURL;
- (void)didReceiveBrowserMessage:(NSDictionary*)message;
@end

@implementation HOBrowserScriptMessageHandler
- (void)userContentController:(WKUserContentController*)userContentController didReceiveScriptMessage:(WKScriptMessage*)message
{
	if([message.body isKindOfClass:[NSDictionary class]] && [message.webView.UIDelegate isKindOfClass:[HOBrowserView class]])
		[(HOBrowserView*)message.webView.UIDelegate didReceiveBrowserMessage:message.body];
}
@end

@implementation HOBrowserView
+ (void)initialize
{
	[NSUserDefaults.standardUserDefaults registerDefaults:@{
		kUserDefaultsDefaultURLProtocolKey: @"https",
	}];
}

+ (WKWebViewConfiguration*)webViewConfiguration
{
	WKWebViewConfiguration* configuration = [WKWebViewConfiguration new];
	configuration.preferences.javaScriptCanOpenWindowsAutomatically = YES;
	[configuration.userContentController addScriptMessageHandler:[HOBrowserScriptMessageHandler new] name:kBrowserMessageName];
	[configuration.userContentController addUserScript:[[WKUserScript alloc] initWithSource:kBrowserUserScript injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
	return configuration;
}

- (instancetype)initWithFrame:(NSRect)aRect
{
	return [self initWithFrame:aRect configuration:[self.class webViewConfiguration]];
}

- (instancetype)initWithFrame:(NSRect)aRect configuration:(WKWebViewConfiguration*)configuration
{
	if(self = [super initWithFrame:aRect])
	{
		_webView = [[HOWebView alloc] initWithFrame:NSZeroRect configuration:configuration];
		_webView.navigationDelegate                  = self;
		_webView.UIDelegate                          = self;
		_webView.allowsBackForwardNavigationGestures = YES;
		if(@available(macOS 13.3, *))
			_webView.inspectable = YES;

		_statusBar = [[HOStatusBar alloc] initWithFrame:NSZeroRect];
		_statusBar.delegate = _webView;

		for(NSString* keyPath in @[ @"loading", @"estimatedProgress", @"canGoBack", @"canGoForward" ])
			[_webView addObserver:self forKeyPath:keyPath options:0 context:kWebViewObservationContext];

		NSDictionary* views = @{
			@"webView":   _webView,
			@"statusBar": _statusBar
		};

		OakAddAutoLayoutViewsToSuperview([views allValues], self);

		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[webView(>=10)]|"            options:0                                                      metrics:nil views:views]];
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[webView(>=10)][statusBar]|" options:NSLayoutFormatAlignAllLeft|NSLayoutFormatAlignAllRight metrics:nil views:views]];
	}
	return self;
}

- (void)dealloc
{
	for(NSString* keyPath in @[ @"loading", @"estimatedProgress", @"canGoBack", @"canGoForward" ])
		[_webView removeObserver:self forKeyPath:keyPath context:kWebViewObservationContext];
	_webView.navigationDelegate = nil;
	_webView.UIDelegate         = nil;
	[_webView stopLoading];
}

- (void)observeValueForKeyPath:(NSString*)keyPath ofObject:(id)object change:(NSDictionary*)change context:(void*)context
{
	if(context != kWebViewObservationContext)
		return [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];

	[self updateBusy];
	_statusBar.canGoBack    = _webView.canGoBack;
	_statusBar.canGoForward = _webView.canGoForward;
}

- (BOOL)isBusy
{
	return _webView.isLoading;
}

- (void)updateBusy
{
	_statusBar.busy     = self.isBusy;
	_statusBar.progress = _webView.isLoading ? _webView.estimatedProgress : 0;
}

- (WKNavigation*)loadFileURL:(NSURL*)url
{
	self.allowedFileURL = url;
	return [_webView loadFileURL:url allowingReadAccessToURL:[NSURL fileURLWithPath:@"/"]];
}

- (void)openExternalURL:(NSURL*)url
{
	[NSWorkspace.sharedWorkspace openURL:url];
}

- (void)didReceiveBrowserMessage:(NSDictionary*)message
{
	if([message[@"type"] isEqualToString:@"status"])
		_statusBar.statusText = [message[@"text"] stringByRemovingPercentEncoding] ?: message[@"text"] ?: @"";
	else if([message[@"type"] isEqualToString:@"console"])
		os_log(OS_LOG_DEFAULT, "%{public}@: %{public}@", _webView.URL.absoluteString, message[@"message"]);
}

// ==============
// = Key Events =
// ==============

// The web view passes all key events (except ESC) to the page, and we cannot know whether the page
// handled them: swallow those it passes on, so that they don’t beep at the end of the responder chain.
- (void)keyDown:(NSEvent*)anEvent
{
}

// ======================
// = Navigation Delegate =
// ======================

- (void)webView:(WKWebView*)webView decidePolicyForNavigationAction:(WKNavigationAction*)action decisionHandler:(void(^)(WKNavigationActionPolicy))decisionHandler
{
	NSURL* url = action.request.URL;
	BOOL mainFrame = action.targetFrame.isMainFrame;

	if([url.scheme isEqualToString:@"tm-file"])
	{
		decisionHandler(WKNavigationActionPolicyCancel);
		if(mainFrame)
			[self loadFileURL:FileURLForTMFileURL(url)];
		return;
	}

	if(IsProtocolRelativeURL(url))
	{
		NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
		components.scheme = [NSUserDefaults.standardUserDefaults stringForKey:kUserDefaultsDefaultURLProtocolKey];
		decisionHandler(WKNavigationActionPolicyCancel);
		[webView loadRequest:[NSURLRequest requestWithURL:components.URL]];
		return;
	}

	if(url.isFileURL)
	{
		if([url isEqual:_allowedFileURL])
		{
			self.allowedFileURL = nil;
			return decisionHandler(WKNavigationActionPolicyAllow);
		}

		NSURL* redirectURL = RedirectURLForFileURL(url);
		if(mainFrame && (redirectURL || !webView.URL.isFileURL)) // From a non-file page we must grant read access first
		{
			decisionHandler(WKNavigationActionPolicyCancel);
			[self loadFileURL:redirectURL ?: url];
			return;
		}
		return decisionHandler(WKNavigationActionPolicyAllow);
	}

	if([WKWebView handlesURLScheme:url.scheme] || [webView.configuration urlSchemeHandlerForURLScheme:url.scheme])
		return decisionHandler(WKNavigationActionPolicyAllow);

	decisionHandler(WKNavigationActionPolicyCancel);
	[self openExternalURL:url];
}

- (void)showLoadError:(NSError*)error
{
	// Navigations we cancel or that something else handles
	if([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled)
		return;
	if([error.domain isEqualToString:@"WebKitErrorDomain"] && (error.code == 102 /* frame load interrupted by policy change */ || error.code == 204 /* plug-in handled load */))
		return;

	NSURL* url       = error.userInfo[NSURLErrorFailingURLErrorKey];
	NSString* option = url.isFileURL ? @" -R" : @"";
	NSString* link   = EscapeHTML(url.absoluteString ?: @"");
	NSString* html   = [NSString stringWithFormat:@"<title>Load Error</title><h1>Load Error</h1><p>WebKit reported <em>%@</em> while loading <tt><a href=\"#\" onClick=\"javascript:TextMate.system('/usr/bin/open%@ &quot;%@&quot;', null)\">%@</a></tt>.</p>", EscapeHTML(error.localizedDescription), option, link, link];
	[_webView loadHTMLString:html baseURL:[NSURL fileURLWithPath:NSTemporaryDirectory()]];
}

- (void)webView:(WKWebView*)webView didFailProvisionalNavigation:(WKNavigation*)navigation withError:(NSError*)error
{
	[self showLoadError:error];
}

- (void)webView:(WKWebView*)webView didFailNavigation:(WKNavigation*)navigation withError:(NSError*)error
{
	[self showLoadError:error];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView*)webView
{
	os_log_error(OS_LOG_DEFAULT, "Web content process terminated for %{public}@", webView.URL.absoluteString);
	self.needsNewWebView = YES;
}

// ===============
// = UI Delegate =
// ===============

- (void)runAlert:(NSAlert*)alert completionHandler:(void(^)(NSModalResponse))handler
{
	if(self.window)
			[alert beginSheetModalForWindow:self.window completionHandler:handler];
	else	handler([alert runModal]);
}

- (void)webView:(WKWebView*)webView runJavaScriptAlertPanelWithMessage:(NSString*)message initiatedByFrame:(WKFrameInfo*)frame completionHandler:(void(^)())completionHandler
{
	NSAlert* alert = [NSAlert tmAlertWithMessageText:NSLocalizedString(@"Script Message", @"JavaScript alert title") informativeText:message buttons:NSLocalizedString(@"OK", @"JavaScript alert confirmation"), nil];
	[self runAlert:alert completionHandler:^(NSModalResponse){ completionHandler(); }];
}

- (void)webView:(WKWebView*)webView runJavaScriptConfirmPanelWithMessage:(NSString*)message initiatedByFrame:(WKFrameInfo*)frame completionHandler:(void(^)(BOOL))completionHandler
{
	NSAlert* alert = [NSAlert tmAlertWithMessageText:NSLocalizedString(@"Script Message", @"JavaScript alert title") informativeText:message buttons:NSLocalizedString(@"OK", @"JavaScript alert confirmation"), NSLocalizedString(@"Cancel", @"JavaScript alert cancel"), nil];
	[self runAlert:alert completionHandler:^(NSModalResponse response){ completionHandler(response == NSAlertFirstButtonReturn); }];
}

- (void)webView:(WKWebView*)webView runJavaScriptTextInputPanelWithPrompt:(NSString*)prompt defaultText:(NSString*)defaultText initiatedByFrame:(WKFrameInfo*)frame completionHandler:(void(^)(NSString*))completionHandler
{
	NSTextField* textField = [NSTextField textFieldWithString:defaultText ?: @""];
	textField.frame = NSMakeRect(0, 0, 300, NSHeight(textField.frame));

	NSAlert* alert = [NSAlert tmAlertWithMessageText:NSLocalizedString(@"Script Message", @"JavaScript alert title") informativeText:prompt buttons:NSLocalizedString(@"OK", @"JavaScript alert confirmation"), NSLocalizedString(@"Cancel", @"JavaScript alert cancel"), nil];
	alert.accessoryView = textField;
	alert.window.initialFirstResponder = textField;
	[self runAlert:alert completionHandler:^(NSModalResponse response){ completionHandler(response == NSAlertFirstButtonReturn ? textField.stringValue : nil); }];
}

- (void)webView:(WKWebView*)webView runOpenPanelWithParameters:(WKOpenPanelParameters*)parameters initiatedByFrame:(WKFrameInfo*)frame completionHandler:(void(^)(NSArray<NSURL*>*))completionHandler
{
	NSOpenPanel* panel = [NSOpenPanel openPanel];
	panel.directoryURL            = [NSURL fileURLWithPath:NSHomeDirectory()];
	panel.allowsMultipleSelection = parameters.allowsMultipleSelection;
	panel.canChooseDirectories    = parameters.allowsDirectories;
	completionHandler([panel runModal] == NSModalResponseOK ? panel.URLs : nil);
}

- (WKWebView*)webView:(WKWebView*)webView createWebViewWithConfiguration:(WKWebViewConfiguration*)configuration forNavigationAction:(WKNavigationAction*)action windowFeatures:(WKWindowFeatures*)windowFeatures
{
	NSWindow* parent = webView.window;
	NSPoint origin = [parent cascadeTopLeftFromPoint:NSMakePoint(NSMinX(parent.frame), NSMaxY(parent.frame))];
	origin.y -= NSHeight(parent.frame);

	HOBrowserView* view = [[HOBrowserView alloc] initWithFrame:NSZeroRect configuration:configuration];
	NSWindow* window = [[NSWindow alloc] initWithContentRect:(NSRect){ origin, NSMakeSize(750, 800) }
	                                               styleMask:(NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable)
	                                                 backing:NSBackingStoreBuffered
	                                                   defer:NO];
	[window bind:NSTitleBinding toObject:view.webView withKeyPath:@"title" options:@{ NSNullPlaceholderBindingOption: @"" }];
	[window setContentView:view];
	[window makeKeyAndOrderFront:self];

	__attribute__ ((unused)) CFTypeRef dummy = CFBridgingRetain(window); // Released when closed
	[window setReleasedWhenClosed:YES];

	return view.webView; // WebKit loads the request into it
}

- (void)webViewDidClose:(WKWebView*)webView
{
	if(![webView tryToPerform:@selector(toggleHTMLOutput:) with:self])
		[webView tryToPerform:@selector(performClose:) with:self];
	self.needsNewWebView = YES;
}

// ============
// = Printing =
// ============

- (IBAction)printDocument:(id)sender
{
	NSPrintInfo* info = [NSPrintInfo.sharedPrintInfo copy];
	NSRect display = NSIntersectionRect(info.imageablePageBounds, (NSRect){ NSZeroPoint, info.paperSize });
	info.leftMargin   = NSMinX(display);
	info.rightMargin  = info.paperSize.width - NSMaxX(display);
	info.topMargin    = info.paperSize.height - NSMaxY(display);
	info.bottomMargin = NSMinY(display);

	NSPrintOperation* printer = [_webView printOperationWithPrintInfo:info];
	printer.view.frame = _webView.bounds; // Else WebKit prints blank pages
	printer.printPanel.options |= NSPrintPanelShowsPaperSize | NSPrintPanelShowsOrientation;
	[printer runOperationModalForWindow:self.window delegate:nil didRunSelector:NULL contextInfo:nil];
}
@end
