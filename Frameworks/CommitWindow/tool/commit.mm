#include <CommitWindow/CommitWindow.h>
#include <ipc/ipc.h>
#include <oak/oak.h>

static double const AppVersion = 1.2;

int main (int argc, char* argv[])
{
	if(argc == 2 && (strcmp(argv[1], "-v") == 0 || strcmp(argv[1], "--version") == 0))
	{
		fprintf(stderr, "%1$s %2$.1f (" __DATE__ ")\n", getprogname(), AppVersion);
		return EX_OK;
	}

	@autoreleasepool {
		char const* tmPid = getenv("TM_PID");
		if(!tmPid)
		{
			fprintf(stderr, "%s: TM_PID not set, run this from a TextMate command\n", getprogname());
			return EX_USAGE;
		}

		std::string const path = ipc::socket_path(OakCommitWindowSocketName(atoi(tmPid)));
		int fd = ipc::connect(path);
		if(fd == -1)
		{
			fprintf(stderr, "%s: failed connecting to ‘%s’: %s\n", getprogname(), path.c_str(), strerror(errno));
			return EX_UNAVAILABLE;
		}

		NSMutableArray* arg = [NSMutableArray array];
		for(size_t i = 0; i < argc; ++i)
			[arg addObject:@(argv[i])];

		std::string error;
		NSDictionary* reply;
		if(ipc::send(fd, @{ kOakCommitWindowArguments: arg, kOakCommitWindowEnvironment: NSProcessInfo.processInfo.environment }, &error))
			reply = ipc::receive(fd, &error); // Blocks until the user commits or cancels
		close(fd);

		if(![reply isKindOfClass:[NSDictionary class]])
		{
			fprintf(stderr, "%s: no reply from TextMate%s%s\n", getprogname(), error.empty() ? "" : ": ", error.c_str());
			return EX_UNAVAILABLE;
		}

		if(NSString* err = reply[kOakCommitWindowStandardError])
			fprintf(stderr, "%s", [err UTF8String]);

		if(NSString* out = reply[kOakCommitWindowStandardOutput])
		{
			fprintf(stdout, "%s", [out UTF8String]);

			if([reply[kOakCommitWindowContinue] boolValue])
				fprintf(stdout, "TM_SCM_COMMIT_CONTINUE=1\n");
		}

		return [reply[kOakCommitWindowReturnCode] intValue];
	}
}
