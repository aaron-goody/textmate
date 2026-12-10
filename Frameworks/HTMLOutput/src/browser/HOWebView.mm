#import "HOWebView.h"
#import <OakAppKit/OakPasteboard.h>
#import <OakFoundation/OakFoundation.h>
#import <document/OakDocument.h>
#import <document/OakDocumentController.h>

@implementation HOWebView
- (void)selectedText:(void(^)(NSString* text))handler
{
	[self evaluateJavaScript:@"window.getSelection().toString()" completionHandler:^(id result, NSError* error){
		handler([result isKindOfClass:[NSString class]] && OakNotEmptyString(result) ? result : nil);
	}];
}

- (void)find:(NSString*)aString backwards:(BOOL)backwards ignoreCase:(BOOL)ignoreCase wrap:(BOOL)wrap completionHandler:(void(^)(BOOL found))handler
{
	WKFindConfiguration* configuration = [WKFindConfiguration new];
	configuration.backwards     = backwards;
	configuration.caseSensitive = !ignoreCase;
	configuration.wraps         = wrap;
	[self findString:aString withConfiguration:configuration completionHandler:^(WKFindResult* result){
		if(handler)
			handler(result.matchFound);
	}];
}

- (void)performFindOperation:(id <OakFindServerProtocol>)aFindServer
{
	switch(aFindServer.findOperation)
	{
		case kFindOperationFind:
		case kFindOperationFindInSelection:
		{
			NSString* findString = aFindServer.findString;
			find::options_t options = aFindServer.findOptions;
			[self find:findString backwards:(options & find::backwards) ignoreCase:(options & find::ignore_case) wrap:(options & find::wrap_around) completionHandler:^(BOOL found){
				if(found)
				{
					[self selectedText:^(NSString* text){
						[aFindServer didFind:1 occurrencesOf:text ?: findString atPosition:text::pos_t::undefined wrapped:NO];
					}];
				}
				else
				{
					[aFindServer didFind:0 occurrencesOf:findString atPosition:text::pos_t::undefined wrapped:NO];
				}
			}];
		}
		break;
	}
}

- (void)findNextOrPrevious:(BOOL)backwards
{
	OakPasteboardEntry* entry = [OakPasteboard.findPasteboard current];
	if(OakNotEmptyString(entry.string))
		[self find:entry.string backwards:backwards ignoreCase:[NSUserDefaults.standardUserDefaults boolForKey:kUserDefaultsFindIgnoreCase] wrap:[NSUserDefaults.standardUserDefaults boolForKey:kUserDefaultsFindWrapAround] completionHandler:nil];
}

- (IBAction)findNext:(id)sender     { [self findNextOrPrevious:NO]; }
- (IBAction)findPrevious:(id)sender { [self findNextOrPrevious:YES]; }

- (IBAction)copySelectionToFindPboard:(id)sender
{
	[self selectedText:^(NSString* text){
		if(text)
				[OakPasteboard.findPasteboard addEntryWithString:text];
		else	NSBeep();
	}];
}

- (IBAction)copySelectionToReplacePboard:(id)sender
{
	[self selectedText:^(NSString* text){
		if(text)
				[OakPasteboard.replacePasteboard addEntryWithString:text];
		else	NSBeep();
	}];
}

- (IBAction)viewSource:(id)sender
{
	NSString* name = OakNotEmptyString(self.title) ? self.title : nil;
	auto show = ^(NSString* source){
		OakDocument* doc = [OakDocument documentWithString:source fileType:@"text.html.basic" customName:name];
		[OakDocumentController.sharedInstance showDocument:doc inProject:nil bringToFront:YES];
	};

	if(NSString* source = _sourceProvider ? _sourceProvider() : nil)
		return show(source);

	[self evaluateJavaScript:@"document.documentElement.outerHTML" completionHandler:^(id result, NSError* error){
		if([result isKindOfClass:[NSString class]])
				show(result);
		else	NSBeep();
	}];
}
@end
