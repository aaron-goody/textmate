#import "HOWebView.h"

@class HOStatusBar;

// A web view with a status bar (link under the mouse, back/forward, busy): HTML output and
// the windows its pages open.
@interface HOBrowserView : NSView <WKNavigationDelegate, WKUIDelegate>
- (instancetype)initWithFrame:(NSRect)aRect configuration:(WKWebViewConfiguration*)configuration;

@property (nonatomic, readonly) HOWebView* webView;
@property (nonatomic, readonly) BOOL needsNewWebView;
@property (nonatomic, readonly) HOStatusBar* statusBar;

// Loads a file: URL with read access to the whole disk (as local pages expect)
- (WKNavigation*)loadFileURL:(NSURL*)url;

// For subclasses
+ (WKWebViewConfiguration*)webViewConfiguration;  // A new configuration; subclasses may add to it
- (void)openExternalURL:(NSURL*)url;               // A URL WebKit does not handle, e.g. txmt:
- (void)updateBusy;                                // Status bar spinner: loading or isBusy
@property (nonatomic, readonly, getter = isBusy) BOOL busy;
@end
