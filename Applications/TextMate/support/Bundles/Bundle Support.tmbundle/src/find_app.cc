#include <unistd.h>
#include <cstdio>
#include <cstring>
#include <string>
#include <ApplicationServices/ApplicationServices.h>

static char const* const AppVersion = "1.2";

static CFURLRef find_by_bundle_identifier (CFStringRef bundleID)
{
	// LSFindApplicationForInfo() no longer resolves bundle identifiers on recent macOS
	CFURLRef res = NULL;
	if(CFArrayRef urls = LSCopyApplicationURLsForBundleIdentifier(bundleID, NULL))
	{
		if(CFArrayGetCount(urls) > 0)
			res = (CFURLRef)CFRetain(CFArrayGetValueAtIndex(urls, 0));
		CFRelease(urls);
	}
	return res;
}

static CFURLRef find_by_name (CFStringRef appName)
{
	// There is no non-deprecated Launch Services API to look up an application by name
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	CFURLRef res = NULL;
	return LSFindApplicationForInfo(kLSUnknownCreator, NULL, appName, NULL, &res) == noErr ? res : NULL;
#pragma clang diagnostic pop
}

int main (int argc, char const* argv[])
{
	if(argc != 2 || strncmp("-", argv[1], 1) == 0)
	{
		fprintf(stderr, "find_app %s: print full path to application\nusage: find_app bundle_identifier\n       find_app application_name.app\n", AppVersion);
		return 1;
	}

	CFStringRef arg = CFStringCreateWithBytes(kCFAllocatorDefault, (UInt8 const*)argv[1], strlen(argv[1]), kCFStringEncodingUTF8, FALSE);
	if(!arg)
		return 1;

	// Only a trailing “.app” means a name: bundle identifiers like com.apple.Safari contain “.app” too
	size_t const len = strlen(argv[1]);
	bool const isName = len > 4 && strcmp(argv[1] + len - 4, ".app") == 0;
	CFURLRef url = isName ? find_by_name(arg) : find_by_bundle_identifier(arg);
	CFRelease(arg);

	int rc = 1;
	if(url)
	{
		std::string path(PATH_MAX, '\0');
		if(CFURLGetFileSystemRepresentation(url, TRUE, (UInt8*)path.data(), path.size()))
		{
			path.resize(strlen(path.c_str()));
			write(STDOUT_FILENO, path.data(), path.size());
			rc = 0;
		}
		CFRelease(url);
	}
	return rc;
}
