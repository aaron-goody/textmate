#ifndef QUICKLOOK_HIGHLIGHT_H_7Q2KX4MD
#define QUICKLOOK_HIGHLIGHT_H_7Q2KX4MD

// Shared by the Quick Look preview and thumbnail extensions: both live in
// TextMate.app/Contents/PlugIns and render a file the way TextMate would.

struct QLHighlightResult
{
	NSAttributedString* text;  // nil when the file type or theme is unknown
	NSColor* backgroundColor;  // the theme’s background for the file type
	NSString* fileType;        // TextMate’s file type (root grammar scope) or nil
};

// Loads settings and the bundle index once per process.
void QLInitialize ();

// maxBytes/maxLines limit how much of the file is read.
QLHighlightResult QLHighlightFile (NSURL* url, NSString* themeUUID, NSFont* defaultFont, BOOL useFileSettings, size_t maxBytes, size_t maxLines);

// The theme TextMate uses for the given appearance (TextMate’s “themeAppearance” preference decides when not ‘auto’).
NSString* QLThemeUUIDForAppearance (NSAppearance* appearance);

#endif /* end of include guard: QUICKLOOK_HIGHLIGHT_H_7Q2KX4MD */
