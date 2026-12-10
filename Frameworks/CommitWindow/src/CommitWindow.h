static NSString* const kOakCommitWindowArguments            = @"arguments";
static NSString* const kOakCommitWindowEnvironment          = @"environment";
static NSString* const kOakCommitWindowStandardOutput       = @"stdout";
static NSString* const kOakCommitWindowStandardError        = @"stderr";
static NSString* const kOakCommitWindowReturnCode           = @"returnCode";
static NSString* const kOakCommitWindowContinue             = @"continue";

// The commit tool sends {arguments, environment} over ipc::socket_path(OakCommitWindowSocketName(«TextMate’s pid»))
// and gets {stdout, stderr, returnCode, continue} back once the user is done.
static inline std::string OakCommitWindowSocketName (pid_t pid) { return "TextMate.CommitWindow." + std::to_string(pid); }

@interface OakCommitWindowServer : NSObject
@property (class, readonly) OakCommitWindowServer* sharedInstance;
@end
