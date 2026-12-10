#import <Cocoa/Cocoa.h>

@protocol TMPlugInController
- (CGFloat)version;
@end

// Version 10: requests go over a Unix domain socket (ipc framework) at $DIALOG_1_PORT_NAME
// instead of Distributed Objects: a dictionary with the method name (kTMDMethod) and its
// arguments, under the argument names used below; replies are the methods’ return values.
static NSInteger TextMateDialogServerProtocolVersion = 10;

static NSString* const kTMDMethod = @"method";
static inline std::string TextMateDialogServerSocketName (pid_t pid) { return "TextMate.Dialog1." + std::to_string(pid); }

@protocol TextMateDialogServerProtocol
- (NSInteger)textMateDialogServerProtocolVersion;
- (id)showNib:(NSString*)aNibPath withParameters:(id)someParameters andInitialValues:(NSDictionary*)initialValues dynamicClasses:(NSDictionary*)dynamicClasses modal:(BOOL)flag center:(BOOL)shouldCenter async:(BOOL)async;

// Async window support
- (id)listNibTokens;

- (id)updateNib:(id)token withParameters:(id)someParameters;
- (id)closeNib:(id)token;
- (id)retrieveNibResults:(id)token;

// Alert
- (id)showAlertForPath:(NSString*)filePath withParameters:(NSDictionary *)parameters modal:(BOOL)modal;

// Menu
- (id)showMenuWithOptions:(NSDictionary*)someOptions;
@end
