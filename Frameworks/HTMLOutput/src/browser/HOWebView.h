#import <OakFoundation/OakFindProtocol.h>

// The web view of HTML output: adds TextMate’s find actions and View Source
@interface HOWebView : WKWebView
- (void)performFindOperation:(id <OakFindServerProtocol>)aFindServer;

- (IBAction)findNext:(id)sender;
- (IBAction)findPrevious:(id)sender;
- (IBAction)copySelectionToFindPboard:(id)sender;
- (IBAction)copySelectionToReplacePboard:(id)sender;
- (IBAction)viewSource:(id)sender;

// The page’s source for View Source; when nil, the serialized DOM is shown
@property (nonatomic, copy) NSString*(^sourceProvider)();
@end
