// Updates of TextMate itself, done by Sparkle (Contents/Frameworks/Sparkle.framework).
//
// Sparkle is loaded when the app starts, it is not linked: a build without it,
// or without an update feed and public key in Info.plist (SUFeedURL and
// SUPublicEDKey), still runs and reports isAvailable == NO.
//
// All properties are KVO compliant, so they can be bound to controls.

@interface SoftwareUpdate : NSObject
@property (class, readonly) SoftwareUpdate* sharedInstance;

// Loads Sparkle and starts checking for updates (if enabled). Call this from applicationWillFinishLaunching:.
- (void)start;

@property (nonatomic, readonly, getter = isAvailable) BOOL available;
@property (nonatomic, readonly) BOOL canCheckForUpdates;
@property (nonatomic, readonly) NSDate* lastUpdateCheckDate;

@property (nonatomic) BOOL automaticallyChecksForUpdates;
@property (nonatomic) BOOL automaticallyDownloadsUpdates;

- (IBAction)checkForUpdate:(id)sender;
@end

NSComparisonResult OakCompareVersionStrings (NSString* lhsString, NSString* rhsString);
