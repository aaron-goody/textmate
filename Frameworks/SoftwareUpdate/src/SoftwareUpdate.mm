#import "SoftwareUpdate.h"

// The subset of Sparkle 2’s API that is used here. Sparkle is loaded at
// runtime, so its classes are only reached through NSClassFromString() and
// these declarations must not be used to reference a class directly.

@protocol TMSparkleUpdater <NSObject>
@property (nonatomic, readonly) BOOL canCheckForUpdates;
@property (nonatomic, readonly, copy) NSDate* lastUpdateCheckDate;
@property (nonatomic) BOOL automaticallyChecksForUpdates;
@property (nonatomic) BOOL automaticallyDownloadsUpdates;
@end

@protocol TMSparkleUpdaterController <NSObject>
- (instancetype)initWithStartingUpdater:(BOOL)startUpdater updaterDelegate:(id)updaterDelegate userDriverDelegate:(id)userDriverDelegate;
- (void)startUpdater;
- (IBAction)checkForUpdates:(id)sender;
@property (nonatomic, readonly) id <TMSparkleUpdater> updater;
@end

// Preferences of TextMate’s own updater, used before Sparkle.
static NSString* const kUserDefaultsLegacyDisableSoftwareUpdateKey = @"SoftwareUpdateDisablePolling";
static NSArray<NSString*>* const kUserDefaultsLegacySoftwareUpdateKeys = @[
	@"SoftwareUpdateDisablePolling", @"SoftwareUpdateAskBeforeUpdating", @"SoftwareUpdateChannel",
	@"SoftwareUpdateLastPoll", @"SoftwareUpdateSuspendUntil", @"SoftwareUpdateDisableReadOnlyFileSystemWarningKey",
];

@interface SoftwareUpdate ()
@property (nonatomic) id <TMSparkleUpdaterController> updaterController;
@property (nonatomic, readonly) id <TMSparkleUpdater> updater;
@end

@implementation SoftwareUpdate
+ (instancetype)sharedInstance
{
	static SoftwareUpdate* sharedInstance = [self new];
	return sharedInstance;
}

+ (NSSet*)keyPathsForValuesAffectingAvailable                     { return [NSSet setWithObject:@"updaterController"]; }
+ (NSSet*)keyPathsForValuesAffectingUpdater                       { return [NSSet setWithObject:@"updaterController"]; }
+ (NSSet*)keyPathsForValuesAffectingCanCheckForUpdates            { return [NSSet setWithObject:@"updater.canCheckForUpdates"]; }
+ (NSSet*)keyPathsForValuesAffectingLastUpdateCheckDate           { return [NSSet setWithObject:@"updater.lastUpdateCheckDate"]; }
+ (NSSet*)keyPathsForValuesAffectingAutomaticallyChecksForUpdates { return [NSSet setWithObject:@"updater.automaticallyChecksForUpdates"]; }
+ (NSSet*)keyPathsForValuesAffectingAutomaticallyDownloadsUpdates { return [NSSet setWithObject:@"updater.automaticallyDownloadsUpdates"]; }

- (void)start
{
	if(_updaterController)
		return;

	NSDictionary* info = NSBundle.mainBundle.infoDictionary;
	if(![info[@"SUFeedURL"] length] || ![info[@"SUPublicEDKey"] length])
	{
		os_log(OS_LOG_DEFAULT, "Software update disabled: no SUFeedURL or SUPublicEDKey in Info.plist");
		return;
	}

	NSURL* frameworkURL = [NSBundle.mainBundle.privateFrameworksURL URLByAppendingPathComponent:@"Sparkle.framework"];
	NSBundle* framework = [NSBundle bundleWithURL:frameworkURL];
	NSError* error;
	if(!framework || ![framework loadAndReturnError:&error])
	{
		os_log_error(OS_LOG_DEFAULT, "Software update disabled: unable to load %{public}@: %{public}@", frameworkURL.path, error.localizedDescription ?: @"not found");
		return;
	}

	Class controllerClass = NSClassFromString(@"SPUStandardUpdaterController");
	if(![controllerClass instancesRespondToSelector:@selector(initWithStartingUpdater:updaterDelegate:userDriverDelegate:)])
	{
		os_log_error(OS_LOG_DEFAULT, "Software update disabled: SPUStandardUpdaterController not found in %{public}@", frameworkURL.path);
		return;
	}

	id <TMSparkleUpdaterController> controller = [(id <TMSparkleUpdaterController>)[controllerClass alloc] initWithStartingUpdater:NO updaterDelegate:nil userDriverDelegate:nil];

	// Carry over “Watch for updates” from TextMate’s previous updater, once.
	NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
	if([defaults objectForKey:kUserDefaultsLegacyDisableSoftwareUpdateKey])
		controller.updater.automaticallyChecksForUpdates = ![defaults boolForKey:kUserDefaultsLegacyDisableSoftwareUpdateKey];
	for(NSString* key in kUserDefaultsLegacySoftwareUpdateKeys)
		[defaults removeObjectForKey:key];

	[controller startUpdater];
	self.updaterController = controller;
}

- (BOOL)isAvailable                    { return _updaterController != nil; }
- (id <TMSparkleUpdater>)updater       { return _updaterController.updater; }
- (BOOL)canCheckForUpdates             { return self.updater.canCheckForUpdates; }
- (NSDate*)lastUpdateCheckDate         { return self.updater.lastUpdateCheckDate; }
- (BOOL)automaticallyChecksForUpdates  { return self.updater.automaticallyChecksForUpdates; }
- (BOOL)automaticallyDownloadsUpdates  { return self.updater.automaticallyDownloadsUpdates; }

- (void)setAutomaticallyChecksForUpdates:(BOOL)flag { self.updater.automaticallyChecksForUpdates = flag; }
- (void)setAutomaticallyDownloadsUpdates:(BOOL)flag { self.updater.automaticallyDownloadsUpdates = flag; }

- (IBAction)checkForUpdate:(id)sender
{
	if(_updaterController)
	{
		[_updaterController checkForUpdates:sender];
	}
	else
	{
		NSAlert* alert = [[NSAlert alloc] init];
		alert.messageText     = @"Software Update Unavailable";
		alert.informativeText = @"This build of TextMate cannot update itself. Releases are available on GitHub.";
		[alert addButtonWithTitle:@"OK"];
		[alert runModal];
	}
}
@end
