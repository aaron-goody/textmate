#import "HOJSBridge.h"
#import "HOJavaScript.h"
#import "add_to_buffer.h"
#import <OakFoundation/NSString Additions.h>
#import <document/OakDocument.h>
#import <document/OakDocumentController.h>
#import <ns/ns.h>
#import <io/exec.h>

static NSString* const kBridgeScheme      = @"tm-bridge";
static NSString* const kBridgeMessageName = @"TextMate";

// ====================
// = HOJSShellCommand =
// ====================

// Runs a command with /bin/sh; output and exit status are reported on the main queue
@interface HOJSShellCommand : NSObject
- (instancetype)initWithCommand:(NSString*)command environment:(std::map<std::string, std::string> const&)environment outputHandler:(void(^)(NSString* text, BOOL isError))outputHandler exitHandler:(void(^)(int status))exitHandler;
- (void)writeToInput:(NSString*)someData;
- (void)closeInput;
- (void)cancel;
@end

@implementation HOJSShellCommand
{
	io::process_t _process;
	std::string _output, _error; // Partial UTF-8 sequences
	void(^_outputHandler)(NSString*, BOOL);
	void(^_exitHandler)(int);
}

- (instancetype)initWithCommand:(NSString*)command environment:(std::map<std::string, std::string> const&)environment outputHandler:(void(^)(NSString* text, BOOL isError))outputHandler exitHandler:(void(^)(int status))exitHandler
{
	if(self = [super init])
	{
		_outputHandler = outputHandler;
		_exitHandler   = exitHandler;

		if(!(_process = io::spawn(std::vector<std::string>{ "/bin/sh", "-c", to_s(command) }, environment)))
			return nil;

		dispatch_group_t group = dispatch_group_create();
		[self readFileDescriptor:_process.out group:group isError:NO];
		[self readFileDescriptor:_process.err group:group isError:YES];

		pid_t pid = _process.pid;
		__block int status = -1;
		dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
			int result = 0;
			if(waitpid(pid, &result, 0) == pid)
				status = WIFEXITED(result) ? WEXITSTATUS(result) : -1;
			else	perror("HOJSShellCommand: waitpid");
		});

		// Readers hand their output to the main queue before leaving the group, so it arrives before this
		dispatch_group_notify(group, dispatch_get_main_queue(), ^{
			close(_process.out);
			close(_process.err);
			[self closeInput];
			_process.pid = -1;

			if(auto handler = std::exchange(_exitHandler, nil))
				handler(status);
			_outputHandler = nil;
		});
	}
	return self;
}

- (void)readFileDescriptor:(int)fd group:(dispatch_group_t)group isError:(BOOL)isError
{
	dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		char buf[8192];
		ssize_t len;
		while((len = read(fd, buf, sizeof(buf))) > 0 || (len == -1 && errno == EINTR))
		{
			if(len == -1)
				continue;

			NSData* data = [NSData dataWithBytes:buf length:len];
			dispatch_async(dispatch_get_main_queue(), ^{
				std::string& pending = isError ? _error : _output;
				auto range = add_bytes_to_utf8_buffer(pending, (char const*)data.bytes, (char const*)data.bytes + data.length, true);
				if(range.first != range.second && _outputHandler)
					_outputHandler([NSString stringWithCxxString:std::string(range.first, range.second)], isError);
			});
		}
	});
}

- (void)writeToInput:(NSString*)someData
{
	if(_process.in != -1)
	{
		char const* bytes = someData.UTF8String;
		if(write(_process.in, bytes, strlen(bytes)) == -1)
			perror("HOJSShellCommand: write");
	}
}

- (void)closeInput
{
	if(_process.in != -1)
		close(std::exchange(_process.in, -1));
}

- (void)cancel
{
	_outputHandler = nil;
	_exitHandler   = nil;
	[self closeInput];
	if(_process)
		kill(_process.pid, SIGINT);
}

- (void)dealloc
{
	[self cancel];
}
@end

// ==============
// = HOJSBridge =
// ==============

@interface HOJSBridgeMessageHandler : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) HOJSBridge* bridge;
@end

@interface HOJSBridge ()
- (void)didReceiveScriptMessage:(WKScriptMessage*)message;
@end

@implementation HOJSBridgeMessageHandler
- (void)userContentController:(WKUserContentController*)userContentController didReceiveScriptMessage:(WKScriptMessage*)message
{
	[_bridge didReceiveScriptMessage:message];
}
@end

@implementation HOJSBridge
{
	NSMutableDictionary<NSNumber*, HOJSShellCommand*>* _asyncCommands;
	NSMapTable<id <WKURLSchemeTask>, HOJSShellCommand*>* _syncCommands;
	HOJSBridgeMessageHandler* _messageHandler;
}

+ (void)addToConfiguration:(WKWebViewConfiguration*)configuration bridge:(HOJSBridge*)bridge
{
	static NSString* const source = [NSString stringWithContentsOfURL:[[NSBundle bundleForClass:self] URLForResource:@"HTMLOutputBridge" withExtension:@"js"] encoding:NSUTF8StringEncoding error:nil];
	if(!source)
	{
		os_log_error(OS_LOG_DEFAULT, "HTMLOutputBridge.js not found");
		return;
	}

	// The user content controller retains its handlers: give it one that does not retain the bridge
	bridge->_messageHandler = [HOJSBridgeMessageHandler new];
	bridge->_messageHandler.bridge = bridge;

	[configuration setURLSchemeHandler:bridge forURLScheme:kBridgeScheme];
	[configuration.userContentController addUserScript:[[WKUserScript alloc] initWithSource:source injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
}

// Pages get the ‘TextMate’ object only while enabled (from their next load), as with WebView:
// the script defines it only when the message handler is there
- (void)setEnabled:(BOOL)flag
{
	if(_enabled == flag)
		return;
	_enabled = flag;

	WKUserContentController* controller = _webView.configuration.userContentController;
	if(!_messageHandler || !controller)
		return;

	if(flag)
			[controller addScriptMessageHandler:_messageHandler name:kBridgeMessageName];
	else	[controller removeScriptMessageHandlerForName:kBridgeMessageName];
}

- (instancetype)init
{
	if(self = [super init])
	{
		_asyncCommands = [NSMutableDictionary dictionary];
		_syncCommands  = [NSMapTable strongToStrongObjectsMapTable];
	}
	return self;
}

- (void)dealloc
{
	[self cancelAllCommands];
}

- (void)cancelAllCommands
{
	for(HOJSShellCommand* command in _asyncCommands.allValues)
		[command cancel];
	[_asyncCommands removeAllObjects];

	// Answer pending synchronous requests, else the page stays blocked (tasks WebKit stopped are no longer here)
	for(id <WKURLSchemeTask> task in [_syncCommands.keyEnumerator allObjects])
	{
		[[_syncCommands objectForKey:task] cancel];
		[_syncCommands removeObjectForKey:task];
		[task didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:task.request.URL statusCode:500 HTTPVersion:@"HTTP/1.1" headerFields:@{ @"Content-Type": @"text/plain" }]];
		[task didReceiveData:[@"Command cancelled" dataUsingEncoding:NSUTF8StringEncoding]];
		[task didFinish];
	}
}

// Requests come from the page’s ‘TextMate’ object, which only file: pages get, and only while enabled
- (BOOL)isAllowedForFrame:(WKFrameInfo*)frame
{
	return _enabled && [frame.securityOrigin.protocol isEqualToString:@"file"];
}

// ======================================================
// = Synchronous TextMate.system(): a sync XHR, POSTed =
// ======================================================

- (void)webView:(WKWebView*)webView startURLSchemeTask:(id <WKURLSchemeTask>)task
{
	NSDictionary* request = task.request.HTTPBody ? [NSJSONSerialization JSONObjectWithData:task.request.HTTPBody options:0 error:nil] : nil;
	NSString* command = [request isKindOfClass:[NSDictionary class]] ? request[@"command"] : nil;

	auto reply = ^(NSInteger statusCode, NSData* body){
		[task didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:task.request.URL statusCode:statusCode HTTPVersion:@"HTTP/1.1" headerFields:@{ @"Content-Type": statusCode == 200 ? @"application/json" : @"text/plain" }]];
		[task didReceiveData:body];
		[task didFinish];
	};

	if(!_enabled || !webView.URL.isFileURL || ![command isKindOfClass:[NSString class]])
		return reply(403, [@"TextMate.system() is not available here" dataUsingEncoding:NSUTF8StringEncoding]);

	NSMutableString* output = [NSMutableString string];
	NSMutableString* error  = [NSMutableString string];

	__weak HOJSBridge* weakSelf = self;
	HOJSShellCommand* shellCommand = [[HOJSShellCommand alloc] initWithCommand:command environment:_environment outputHandler:^(NSString* text, BOOL isError){
		[isError ? error : output appendString:text];
	} exitHandler:^(int status){
		if(HOJSBridge* strongSelf = weakSelf)
			[strongSelf->_syncCommands removeObjectForKey:task];
		reply(200, [NSJSONSerialization dataWithJSONObject:@{ @"outputString": output, @"errorString": error, @"status": @(status) } options:0 error:nil]);
	}];

	if(!shellCommand)
		return reply(500, [@"Unable to run the command" dataUsingEncoding:NSUTF8StringEncoding]);

	[shellCommand closeInput];
	[_syncCommands setObject:shellCommand forKey:task];
}

- (void)webView:(WKWebView*)webView stopURLSchemeTask:(id <WKURLSchemeTask>)task
{
	[[_syncCommands objectForKey:task] cancel]; // Its exit handler must not use the task anymore
	[_syncCommands removeObjectForKey:task];
}

// ==================================================
// = Everything else: messages from the page’s side =
// ==================================================

- (void)didReceiveScriptMessage:(WKScriptMessage*)message
{
	NSDictionary* body = message.body;
	if(![body isKindOfClass:[NSDictionary class]] || ![self isAllowedForFrame:message.frameInfo])
		return;

	NSString* action = body[@"action"];
	id identifier = body[@"identifier"];
	if([action isEqualToString:@"system"])
	{
		NSString* command = body[@"command"];
		if(![command isKindOfClass:[NSString class]] || ![identifier isKindOfClass:[NSNumber class]])
			return;

		__weak HOJSBridge* weakSelf = self;
		_asyncCommands[identifier] = [[HOJSShellCommand alloc] initWithCommand:command environment:_environment outputHandler:^(NSString* text, BOOL isError){
			[weakSelf sendCommandEvent:identifier type:isError ? @"error" : @"output" value:HOJavaScriptString(text)];
		} exitHandler:^(int status){
			if(HOJSBridge* strongSelf = weakSelf)
			{
				[strongSelf sendCommandEvent:identifier type:@"exit" value:[NSString stringWithFormat:@"%d", status]];
				[strongSelf->_asyncCommands removeObjectForKey:identifier];
			}
		}];
		if(!_asyncCommands[identifier])
			[self sendCommandEvent:identifier type:@"exit" value:@"-1"];
	}
	else if([action isEqualToString:@"write"])
	{
		if([body[@"string"] isKindOfClass:[NSString class]])
			[_asyncCommands[identifier] writeToInput:body[@"string"]];
	}
	else if([action isEqualToString:@"close"])
	{
		[_asyncCommands[identifier] closeInput];
	}
	else if([action isEqualToString:@"cancel"])
	{
		[_asyncCommands[identifier] cancel];
		[_asyncCommands removeObjectForKey:identifier];
	}
	else if([action isEqualToString:@"log"])
	{
		NSLog(@"JavaScript Log: %@", body[@"message"]);
	}
	else if([action isEqualToString:@"open"])
	{
		[self openFile:body[@"path"] withOptions:body[@"options"]];
	}
	else if([action isEqualToString:@"busy"])
	{
		_delegate.busy = [body[@"value"] boolValue];
	}
	else if([action isEqualToString:@"progress"])
	{
		_delegate.progress = [body[@"value"] doubleValue];
	}
}

- (void)sendCommandEvent:(id)identifier type:(NSString*)type value:(NSString*)javaScriptValue
{
	[_webView evaluateJavaScript:[NSString stringWithFormat:@"window.TextMate && TextMate._commandEvent(%@, '%@', %@);", identifier, type, javaScriptValue] completionHandler:nil];
}

- (void)openFile:(NSString*)path withOptions:(id)options
{
	if(![path isKindOfClass:[NSString class]])
		return;

	text::range_t range = text::range_t::undefined;
	if([options isKindOfClass:[NSNumber class]])
		range = text::pos_t([options intValue]-1, 0);
	else if([options isKindOfClass:[NSString class]])
		range = to_s(options);
	if(OakDocument* doc = [OakDocumentController.sharedInstance documentWithPath:path])
		[OakDocumentController.sharedInstance showDocument:doc andSelect:range inProject:nil bringToFront:YES];
}
@end
