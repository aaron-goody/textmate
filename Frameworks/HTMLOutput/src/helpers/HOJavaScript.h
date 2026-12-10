#ifndef HO_JAVASCRIPT_H_4K2W8N1D
#define HO_JAVASCRIPT_H_4K2W8N1D

// A JavaScript string literal for ‘str’, for code passed to evaluateJavaScript:
static inline NSString* HOJavaScriptString (NSString* str)
{
	NSData* json = [NSJSONSerialization dataWithJSONObject:@[ str ?: @"" ] options:0 error:nil];
	NSString* array = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
	return [array substringWithRange:NSMakeRange(1, array.length - 2)]; // Strip [ and ]
}

#endif /* end of include guard: HO_JAVASCRIPT_H_4K2W8N1D */
