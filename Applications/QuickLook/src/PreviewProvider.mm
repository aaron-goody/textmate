#import <QuickLookHighlight/highlight.h>
#import <QuickLookUI/QuickLookUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Data-based preview (macOS 12+): Quick Look shows the RTF we return.

API_AVAILABLE(macos(12.0))
@interface TMQuickLookPreviewProvider : QLPreviewProvider <QLPreviewingController>
@end

@implementation TMQuickLookPreviewProvider
- (void)providePreviewForFileRequest:(QLFilePreviewRequest*)request completionHandler:(void(^)(QLPreviewReply* reply, NSError* error))handler
{
	NSURL* url = request.fileURL;
	os_log_debug(OS_LOG_DEFAULT, "TextMate Quick Look preview for %{public}@", request.fileURL.lastPathComponent);

	QLHighlightResult res = QLHighlightFile(url, QLThemeUUIDForAppearance(NSAppearance.currentDrawingAppearance), [NSFont userFixedPitchFontOfSize:0], YES, 256*1024, SIZE_T_MAX);
	if(!res.text)
	{
		// Unreadable as text or no theme: let Quick Look show the raw text
		handler([[QLPreviewReply alloc] initWithDataOfContentType:UTTypePlainText contentSize:CGSizeZero dataCreationBlock:^NSData*(QLPreviewReply* reply, NSError** error){
			reply.stringEncoding = NSUTF8StringEncoding;
			return [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
		}], nil);
		return;
	}

	NSData* rtf = [res.text RTFFromRange:NSMakeRange(0, res.text.length) documentAttributes:@{
		NSDocumentTypeDocumentAttribute:    res.fileType ?: NSRTFTextDocumentType,
		NSBackgroundColorDocumentAttribute: res.backgroundColor ?: NSColor.whiteColor,
	}];

	handler([[QLPreviewReply alloc] initWithDataOfContentType:UTTypeRTF contentSize:CGSizeZero dataCreationBlock:^NSData*(QLPreviewReply* reply, NSError** error){
		return rtf;
	}], nil);
}
@end
