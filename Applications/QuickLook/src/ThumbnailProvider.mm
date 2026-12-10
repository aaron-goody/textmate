#import <QuickLookHighlight/highlight.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <theme/theme.h>

// Thumbnails show the start of the file in small type with the Mac Classic theme,
// on a white page, like TextMate’s old Quick Look generator did.

API_AVAILABLE(macos(12.0))
@interface TMQuickLookThumbnailProvider : QLThumbnailProvider
@end

@implementation TMQuickLookThumbnailProvider
- (void)provideThumbnailForFileRequest:(QLFileThumbnailRequest*)request completionHandler:(void(^)(QLThumbnailReply* reply, NSError* error))handler
{
	CGSize const size = request.maximumSize;
	os_log_debug(OS_LOG_DEFAULT, "TextMate Quick Look thumbnail for %{public}@", request.fileURL.lastPathComponent);
	CGFloat const fontSize = MAX(4, round(size.width / 32));

	QLHighlightResult res = QLHighlightFile(request.fileURL, @(kMacClassicThemeUUID), [NSFont userFixedPitchFontOfSize:fontSize], NO, 4096, 80);
	if(!res.text)
		return handler(nil, nil); // Unreadable: let the system draw its default thumbnail

	NSAttributedString* text = res.text;
	NSColor* background = res.backgroundColor ?: NSColor.whiteColor;

	handler([QLThumbnailReply replyWithContextSize:size currentContextDrawingBlock:^BOOL{
		NSRect const bounds = NSMakeRect(0, 0, size.width, size.height);
		[background set];
		NSRectFill(bounds);

		// Lays the text out from the top of the rectangle (the context is not flipped)
		CGFloat const inset = MAX(2, round(size.width / 64));
		[text drawWithRect:NSMakeRect(inset, inset, size.width - 2*inset, size.height - 2*inset) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingTruncatesLastVisibleLine];
		return YES;
	}], nil);
}
@end
