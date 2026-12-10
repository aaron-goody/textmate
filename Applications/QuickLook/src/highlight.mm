#import "highlight.h"
#import <OSAKit/OSAKit.h>
#import <OakSystem/application.h>
#import <buffer/buffer.h>
#import <bundles/bundles.h>
#import <file/bytes.h>
#import <file/type.h>
#import <file/reader.h>
#import <io/path.h>
#import <ns/ns.h>
#import <plist/fs_cache.h>
#import <scope/scope.h>
#import <settings/settings.h>
#import <theme/theme.h>
#import <OakFoundation/NSString Additions.h>

static os_log_t const kLog = os_log_create("com.macromates.TextMate.QuickLook", "Highlight");

// The extensions are sandboxed: reading from ~/Library relies on the
// read-only temporary exceptions in Entitlements.plist.

void QLInitialize ()
{
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		// The extension is TextMate.app/Contents/PlugIns/«name».appex
		NSURL* appURL = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
		oak::application_t::set_path(to_s(appURL.path));

		NSBundle* appBundle = [NSBundle bundleWithURL:appURL];
		settings_t::set_default_settings_path(to_s([appBundle pathForResource:@"Default" ofType:@"tmProperties"]));
		settings_t::set_global_settings_path(path::join(path::home(), "Library/Application Support/TextMate/Global.tmProperties"));

		std::vector<std::string> paths;
		for(auto path : bundles::locations()) // includes the app’s SharedSupport, via oak::application_t::path()
			paths.push_back(path::join(path, "Bundles"));

		plist::cache_t cache;
		cache.load_capnp(path::join(path::home(), "Library/Caches/com.macromates.TextMate/BundlesIndex.binary"));

		auto index = create_bundle_index(paths, cache);
		bundles::set_index(index.first, index.second);
		os_log_info(kLog, "Loaded %zu bundle items, app at %{public}@", index.first.size(), appURL.path);
	});
}

NSString* QLThemeUUIDForAppearance (NSAppearance* appearance)
{
	NSUserDefaults* userDefaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.macromates.TextMate"];
	NSString* themeAppearance = [userDefaults stringForKey:@"themeAppearance"];

	BOOL darkMode = [themeAppearance isEqualToString:@"dark"];
	if(!darkMode && ![themeAppearance isEqualToString:@"light"]) // If it is not ‘light’ then assume ‘auto’
		darkMode = [[appearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] isEqualToString:NSAppearanceNameDarkAqua];

	// TextMate registers these defaults at runtime, so they are only stored once changed
	NSString* themeUUID = [userDefaults stringForKey:darkMode ? @"darkModeThemeUUID" : @"universalThemeUUID"];
	return themeUUID ?: @(darkMode ? kTwilightThemeUUID : kMacClassicThemeUUID);
}

static std::string setup_buffer (NSURL* url, ng::buffer_t& buffer, size_t maxBytes, size_t maxLines)
{
	std::string const filePath = to_s(url.path);

	std::string fileContents = NULL_STR;
	if(path::extension(filePath) == ".scpt")
	{
		@autoreleasepool {
			NSDictionary* err = nil;
			if(OSAScript* script = [[OSAScript alloc] initWithContentsOfURL:url error:&err])
			{
				fileContents = to_s(script.source ?: @"");
				std::replace(fileContents.begin(), fileContents.end(), '\r', '\n');
			}
		}
	}

	if(fileContents == NULL_STR)
		fileContents = file::read_utf8(filePath, nullptr, maxBytes);
	if(fileContents == NULL_STR)
		return NULL_STR;

	if(maxLines != SIZE_T_MAX)
		fileContents.erase(std::find_if(fileContents.begin(), fileContents.end(), [&maxLines](char ch) { return ch == '\n' && --maxLines == 0; }), fileContents.end());

	buffer.insert(0, fileContents);

	// Apply appropriate grammar, unknown file types are shown as plain text
	std::string fileType = file::type(filePath, std::make_shared<io::bytes_t>(fileContents.data(), fileContents.size(), false));
	if(fileType == NULL_STR)
		fileType = "text.plain";

	for(auto item : bundles::query(bundles::kFieldGrammarScope, fileType, scope::wildcard, bundles::kItemTypeGrammar))
	{
		buffer.set_grammar(item);
		break;
	}

	return fileType;
}

QLHighlightResult QLHighlightFile (NSURL* url, NSString* themeUUID, NSFont* defaultFont, BOOL useFileSettings, size_t maxBytes, size_t maxLines)
{
	QLInitialize();

	ng::buffer_t buffer;
	std::string const fileType = setup_buffer(url, buffer, maxBytes, maxLines);
	if(fileType == NULL_STR) // Unreadable
	{
		os_log_info(kLog, "Unable to read %{public}@", url.lastPathComponent);
		return { };
	}

	bundles::item_ptr themeItem = bundles::lookup(to_s(themeUUID));
	theme_ptr theme = themeItem ? parse_theme(themeItem) : theme_ptr();
	if(!theme)
	{
		os_log_info(kLog, "Theme %{public}@ not found", themeUUID);
		return { };
	}

	std::string fontName = to_s(defaultFont.fontName);
	CGFloat fontSize     = defaultFont.pointSize;
	if(useFileSettings)
	{
		settings_t const settings = settings_for_path(to_s(url.path), fileType);
		fontName = settings.get(kSettingsFontNameKey, fontName);
		fontSize = settings.get(kSettingsFontSizeKey, fontSize);
	}
	theme = theme->copy_with_font_name_and_size(fontName, fontSize);

	// Perform syntax highlighting
	buffer.wait_for_repair();
	std::map<size_t, scope::scope_t> scopes = buffer.scopes(0, buffer.size());
	if(scopes.empty())
		scopes.emplace(0, fileType);

	NSMutableAttributedString* output = [[NSMutableAttributedString alloc] init];
	size_t from = 0;
	for(auto pair = scopes.begin(); pair != scopes.end(); )
	{
		styles_t styles = theme->styles_for_scope(pair->second);

		size_t to = ++pair != scopes.end() ? pair->first : buffer.size();

		[output appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithCxxString:buffer.substr(from, to)] attributes:@{
			NSForegroundColorAttributeName:    [NSColor colorWithCGColor:styles.foreground()],
			NSBackgroundColorAttributeName:    [NSColor colorWithCGColor:styles.background()],
			NSFontAttributeName:               (__bridge NSFont*)styles.font(),
			NSUnderlineStyleAttributeName:     @(styles.underlined() ? NSUnderlineStyleSingle : NSUnderlineStyleNone),
			NSStrikethroughStyleAttributeName: @(styles.strikethrough() ? NSUnderlineStyleSingle : NSUnderlineStyleNone),
		}]];

		from = to;
	}

	return { output, [NSColor colorWithCGColor:theme->background(fileType)], to_ns(fileType) };
}
