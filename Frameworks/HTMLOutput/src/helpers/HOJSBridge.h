@protocol HOJSBridgeDelegate
@property (nonatomic, getter = isBusy) BOOL busy;
@property (nonatomic) CGFloat progress;
@end

// Native side of the ‘TextMate’ JavaScript object (resources/HTMLOutputBridge.js): add it to
// a WKWebViewConfiguration before creating the web view. Only file: pages get the object.
@interface HOJSBridge : NSObject <WKURLSchemeHandler>
+ (void)addToConfiguration:(WKWebViewConfiguration*)configuration bridge:(HOJSBridge*)bridge;

@property (nonatomic, weak) WKWebView* webView;
@property (nonatomic, weak) id <HOJSBridgeDelegate> delegate;
@property (nonatomic, getter = isEnabled) BOOL enabled;
@property (nonatomic) std::map<std::string, std::string> environment;

- (void)cancelAllCommands;
@end
