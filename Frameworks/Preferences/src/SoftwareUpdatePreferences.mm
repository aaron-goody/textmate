#import "SoftwareUpdatePreferences.h"
#import "Keys.h"
#import <OakAppKit/NSImage Additions.h>
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <SoftwareUpdate/SoftwareUpdate.h>

@interface SoftwareUpdatePreferences ()
{
	id _relativeDateUserDefaultsObserver;
	NSTimer* _relativeDateUpdateTimer;
}
@property (nonatomic) NSString* relativeStringForLastCheck;
@end

@implementation SoftwareUpdatePreferences
+ (NSSet*)keyPathsForValuesAffectingLastCheckDescription { return [NSSet setWithObjects:@"softwareUpdateController.available", @"relativeStringForLastCheck", nil]; }

- (id)init
{
	return [super initWithNibName:nil label:@"Software Update" image:[NSImage imageNamed:@"Software Update" inSameBundleAsClass:[self class]]];
}

- (SoftwareUpdate*)softwareUpdateController
{
	return SoftwareUpdate.sharedInstance;
}

- (NSString*)lastCheckDescription
{
	if(!self.softwareUpdateController.isAvailable)
		return @"Not available in this build";
	return _relativeStringForLastCheck ?: @"Never";
}

- (NSString*)relativeStringForDate:(NSDate*)date
{
	if(!date)
		return nil;

#if defined(MAC_OS_X_VERSION_10_15) && (MAC_OS_X_VERSION_10_15 <= MAC_OS_X_VERSION_MAX_ALLOWED)
	if(@available(macos 10.15, *))
	{
		return -[date timeIntervalSinceNow] < 5 ? @"Just now" : [[[NSRelativeDateTimeFormatter alloc] init] localizedStringForDate:date relativeToDate:NSDate.now];
	}
	else
#endif
	{
		NSTimeInterval const minute =  60;
		NSTimeInterval const hour   =  60*minute;
		NSTimeInterval const day    =  24*hour;
		NSTimeInterval const week   =   7*day;
		NSTimeInterval const month  =  31*day;
		NSTimeInterval const year   = 365*day;

		NSString* res;

		NSTimeInterval t = -[date timeIntervalSinceNow];
		if(t < 1)
			res = @"Just now";
		else if(t < minute)
			res = @"Less than a minute ago";
		else if(t < 2 * minute)
			res = @"1 minute ago";
		else if(t < hour)
			res = [NSString stringWithFormat:@"%.0f minutes ago", t / minute];
		else if(t < 2 * hour)
			res = @"1 hour ago";
		else if(t < day)
			res = [NSString stringWithFormat:@"%.0f hours ago", t / hour];
		else if(t < 2*day)
			res = @"Yesterday";
		else if(t < week)
			res = [NSString stringWithFormat:@"%.0f days ago", t / day];
		else if(t < 2*week)
			res = @"Last week";
		else if(t < month)
			res = [NSString stringWithFormat:@"%.0f weeks ago", t / week];
		else if(t < 2*month)
			res = @"Last month";
		else if(t < year)
			res = [NSString stringWithFormat:@"%.0f months ago", t / month];
		else if(t < 2*year)
			res = @"Last year";
		else
			res = [NSString stringWithFormat:@"%.0f years ago", t / year];

		return res;
	}
}

- (void)viewWillAppear
{
	_relativeDateUserDefaultsObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:NSUserDefaults.standardUserDefaults queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* notification){
		self.relativeStringForLastCheck = [self relativeStringForDate:self.softwareUpdateController.lastUpdateCheckDate];
	}];

	_relativeDateUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer* timer){
		self.relativeStringForLastCheck = [self relativeStringForDate:self.softwareUpdateController.lastUpdateCheckDate];
	}];

	self.relativeStringForLastCheck = [self relativeStringForDate:self.softwareUpdateController.lastUpdateCheckDate];
}

- (void)viewDidDisappear
{
	[_relativeDateUpdateTimer invalidate];
	[NSNotificationCenter.defaultCenter removeObserver:_relativeDateUserDefaultsObserver];
}

- (void)loadView
{
	NSButton* checkAutomaticallyCheckBox    = OakCreateCheckBox(@"Check for updates automatically");
	NSButton* downloadAutomaticallyCheckBox = OakCreateCheckBox(@"Download and install updates automatically");

	NSTextField* lastCheckTextField        = OakCreateLabel(@"Some time ago");
	NSButton* checkNowButton               = [NSButton buttonWithTitle:@"Check Now" target:self.softwareUpdateController action:@selector(checkForUpdate:)];

	NSButton* submitCrashReportsCheckBox   = OakCreateCheckBox(@"Submit to MacroMates");

	NSTextField* contactTextField          = [NSTextField textFieldWithString:@"Anonymous"];

	NSFont* smallFont = [NSFont messageFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
	contactTextField.font        = smallFont;
	contactTextField.controlSize = NSControlSizeSmall;

	NSStackView* contactStackView = [NSStackView stackViewWithViews:@[
		OakCreateLabel(@"Contact:", smallFont), contactTextField
	]];
	contactStackView.alignment  = NSLayoutAttributeFirstBaseline;
	contactStackView.edgeInsets = { .left = 18 };
	[contactStackView setHuggingPriority:NSLayoutPriorityDefaultHigh-1 forOrientation:NSLayoutConstraintOrientationVertical];

	NSGridView* gridView = [NSGridView gridViewWithViews:@[
		@[ OakCreateLabel(@"Software update:"),        checkAutomaticallyCheckBox        ],
		@[ NSGridCell.emptyContentView,                downloadAutomaticallyCheckBox     ],
		@[ ],
		@[ OakCreateLabel(@"Last check:"),             lastCheckTextField                ],
		@[ NSGridCell.emptyContentView,                checkNowButton                    ],
		@[ ],
		@[ OakCreateLabel(@"Crash reports:"),          submitCrashReportsCheckBox        ],
		@[ NSGridCell.emptyContentView,                contactStackView                  ],
	]];

	[contactTextField.trailingAnchor constraintEqualToAnchor:downloadAutomaticallyCheckBox.trailingAnchor].active = YES;

	self.view = OakSetupGridViewWithSeparators(gridView, { 2, 5 });

	[checkAutomaticallyCheckBox    bind:NSValueBinding      toObject:self.softwareUpdateController                         withKeyPath:@"automaticallyChecksForUpdates"                                                  options:nil];
	[downloadAutomaticallyCheckBox bind:NSValueBinding      toObject:self.softwareUpdateController                         withKeyPath:@"automaticallyDownloadsUpdates"                                                  options:nil];
	[lastCheckTextField           bind:NSValueBinding       toObject:self                                                  withKeyPath:@"lastCheckDescription"                                                           options:nil];
	[submitCrashReportsCheckBox   bind:NSValueBinding       toObject:NSUserDefaultsController.sharedUserDefaultsController withKeyPath:[NSString stringWithFormat:@"values.%@", kUserDefaultsDisableCrashReportingKey]   options:@{ NSValueTransformerNameBindingOption: NSNegateBooleanTransformerName }];
	[contactTextField             bind:NSValueBinding       toObject:NSUserDefaultsController.sharedUserDefaultsController withKeyPath:[NSString stringWithFormat:@"values.%@", kUserDefaultsCrashReportsContactInfoKey] options:nil];

	[checkAutomaticallyCheckBox    bind:NSEnabledBinding    toObject:self.softwareUpdateController                         withKeyPath:@"available"                                                                      options:nil];
	[downloadAutomaticallyCheckBox bind:NSEnabledBinding    toObject:self.softwareUpdateController                         withKeyPath:@"available"                                                                      options:nil];
	[downloadAutomaticallyCheckBox bind:@"enabled2"         toObject:self.softwareUpdateController                         withKeyPath:@"automaticallyChecksForUpdates"                                                  options:nil];
	[checkNowButton                bind:NSEnabledBinding    toObject:self.softwareUpdateController                         withKeyPath:@"canCheckForUpdates"                                                             options:nil];
	[contactTextField             bind:NSEnabledBinding     toObject:NSUserDefaultsController.sharedUserDefaultsController withKeyPath:[NSString stringWithFormat:@"values.%@", kUserDefaultsDisableCrashReportingKey]   options:@{ NSValueTransformerNameBindingOption: NSNegateBooleanTransformerName }];
}
@end
