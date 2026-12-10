#import "ipc.h"
#import <os/log.h>
#import <sys/stat.h>

static size_t const kMaxMessageSize = 256 << 20;

static os_log_t ipc_log ()
{
	static os_log_t log = os_log_create("com.macromates.TextMate", "ipc");
	return log;
}

static void perform_on_main_run_loop (void(^block)())
{
	CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, block);
	CFRunLoopWakeUp(CFRunLoopGetMain());
}

static void set_no_sigpipe (int fd)
{
	int on = 1;
	setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
}

static NSData* encode (id plist, std::string* error)
{
	NSError* err = nil;
	NSData* data = plist ? [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:&err] : nil;
	if(!data || data.length > kMaxMessageSize)
	{
		if(error)
			*error = data ? "message too large" : (err.localizedDescription ?: @"not a property list").UTF8String;
		return nil;
	}

	uint32_t const length = htonl(data.length);
	NSMutableData* message = [NSMutableData dataWithBytes:&length length:sizeof(length)];
	[message appendData:data];
	return message;
}

static id decode (char const* bytes, size_t length, std::string* error)
{
	NSError* err = nil;
	id plist = [NSPropertyListSerialization propertyListWithData:[NSData dataWithBytesNoCopy:(void*)bytes length:length freeWhenDone:NO] options:NSPropertyListMutableContainers format:nullptr error:&err];
	if(!plist && error)
		*error = (err.localizedDescription ?: @"invalid property list").UTF8String;
	return plist;
}

static bool write_all (int fd, char const* bytes, size_t length)
{
	while(length)
	{
		ssize_t len = write(fd, bytes, length);
		if(len == -1 && errno == EINTR)
			continue;
		if(len <= 0)
			return false;
		bytes += len;
		length -= len;
	}
	return true;
}

static bool read_all (int fd, char* bytes, size_t length, bool* eof)
{
	*eof = false;
	for(size_t offset = 0; offset < length; )
	{
		ssize_t len = read(fd, bytes + offset, length - offset);
		if(len == -1 && errno == EINTR)
			continue;
		if(len <= 0)
		{
			*eof = len == 0 && offset == 0;
			return false;
		}
		offset += len;
	}
	return true;
}

// ==============
// = Connection =
// ==============

namespace
{
	struct server_connection_t : ipc::connection_t, std::enable_shared_from_this<server_connection_t>
	{
		server_connection_t (int fd, std::function<void(ipc::connection_ptr, id)> const& handler) : _fd(fd), _handler(handler)
		{
			_queue = dispatch_queue_create("com.macromates.TextMate.ipc.connection", DISPATCH_QUEUE_SERIAL);
		}

		~server_connection_t ()
		{
			if(_fd != -1)
				::close(_fd);
		}

		void start ()
		{
			auto self = shared_from_this();
			_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, _fd, 0, _queue);
			dispatch_source_set_event_handler(_source, ^{ self->did_read(); });
			dispatch_source_set_cancel_handler(_source, ^{ self->_source = nil; });
			dispatch_resume(_source);
		}

		bool reply (id plist) override
		{
			std::string error;
			NSData* message = encode(plist, &error);
			if(!message)
			{
				os_log_error(ipc_log(), "Unable to send reply: %{public}s", error.c_str());
				return false;
			}

			auto self = shared_from_this();
			dispatch_async(_queue, ^{
				if(self->_fd != -1 && !write_all(self->_fd, (char const*)message.bytes, message.length))
					os_log_info(ipc_log(), "Unable to send reply: %{public}s", strerror(errno));
			});
			return true;
		}

		void close () override
		{
			auto self = shared_from_this();
			dispatch_async(_queue, ^{
				self->_closed = true;
				self->shutdown();
			});
		}

		void on_disconnect (std::function<void()> const& callback) override
		{
			if(_disconnected)
					perform_on_main_run_loop(^{ callback(); });
			else	_disconnect_callbacks.push_back(callback);
		}

	private:
		// Runs on _queue
		void did_read ()
		{
			char buf[8192];
			ssize_t len = read(_fd, buf, sizeof(buf));
			if(len == -1 && (errno == EINTR || errno == EAGAIN))
				return;
			if(len <= 0)
				return shutdown();

			_buffer.insert(_buffer.end(), buf, buf + len);
			while(_buffer.size() >= sizeof(uint32_t))
			{
				uint32_t length;
				memcpy(&length, _buffer.data(), sizeof(length));
				length = ntohl(length);
				if(length > kMaxMessageSize)
				{
					os_log_error(ipc_log(), "Message too large: %u bytes", length);
					return shutdown();
				}

				if(_buffer.size() < sizeof(uint32_t) + length)
					break;

				std::string error;
				id plist = decode(_buffer.data() + sizeof(uint32_t), length, &error);
				_buffer.erase(_buffer.begin(), _buffer.begin() + sizeof(uint32_t) + length);
				if(!plist)
				{
					os_log_error(ipc_log(), "Invalid message: %{public}s", error.c_str());
					return shutdown();
				}

				auto self = shared_from_this();
				perform_on_main_run_loop(^{ self->_handler(self, plist); });
			}
		}

		// Runs on _queue: stop reading; tell the peer (shutdown) and our client (callbacks)
		void shutdown ()
		{
			if(_source)
				dispatch_source_cancel(_source);
			if(_fd != -1)
				::shutdown(_fd, SHUT_RDWR);

			auto self = shared_from_this();
			perform_on_main_run_loop(^{
				if(self->_disconnected)
					return;
				self->_disconnected = true;

				auto callbacks = std::move(self->_disconnect_callbacks);
				if(!self->_closed)
				{
					for(auto const& callback : callbacks)
						callback();
				}
			});
		}

		int _fd;
		std::function<void(ipc::connection_ptr, id)> _handler;
		dispatch_queue_t _queue;
		dispatch_source_t _source;
		std::vector<char> _buffer;
		std::atomic<bool> _closed = false;

		// Main thread
		bool _disconnected = false;
		std::vector<std::function<void()>> _disconnect_callbacks;
	};
}

// ==========
// = Server =
// ==========

namespace ipc
{
	static std::mutex& socket_paths_mutex ()             { static auto mutex = new std::mutex; return *mutex; }
	static std::set<std::string>& socket_paths ()         { static auto paths = new std::set<std::string>; return *paths; }

	static void remove_socket_paths ()
	{
		std::lock_guard<std::mutex> lock(socket_paths_mutex());
		for(auto const& path : socket_paths())
			unlink(path.c_str());
	}

	struct server_t::listener_t
	{
		listener_t (int fd, std::function<void(connection_ptr, id)> const& handler)
		{
			_queue  = dispatch_queue_create("com.macromates.TextMate.ipc.server", DISPATCH_QUEUE_SERIAL);
			_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, _queue);

			auto handlerCopy = handler;
			dispatch_source_set_event_handler(_source, ^{
				int client = accept(fd, nullptr, nullptr);
				if(client == -1)
					return;

				uid_t uid; gid_t gid;
				if(getpeereid(client, &uid, &gid) == -1 || uid != getuid())
				{
					os_log_error(ipc_log(), "Rejected connection from uid %d", uid);
					::close(client);
					return;
				}

				set_no_sigpipe(client);
				auto connection = std::make_shared<server_connection_t>(client, handlerCopy);
				connection->start();
			});
			dispatch_source_set_cancel_handler(_source, ^{ ::close(fd); });
			dispatch_resume(_source);
		}

		~listener_t ()
		{
			dispatch_source_cancel(_source);
		}

	private:
		dispatch_queue_t _queue;
		dispatch_source_t _source;
	};

	std::string socket_path (std::string const& name)
	{
		char tmpDir[PATH_MAX];
		if(confstr(_CS_DARWIN_USER_TEMP_DIR, tmpDir, sizeof(tmpDir)) == 0)
			strlcpy(tmpDir, "/tmp/", sizeof(tmpDir));
		return std::string(tmpDir) + (tmpDir[strlen(tmpDir)-1] == '/' ? "" : "/") + name;
	}

	server_t::server_t (std::string const& name, std::function<void(connection_ptr, id)> const& handler)
	{
		std::string const path = socket_path(name);

		struct sockaddr_un addr = { 0, AF_UNIX };
		if(path.size() >= sizeof(addr.sun_path))
		{
			os_log_error(ipc_log(), "Socket path too long: %{public}s", path.c_str());
			return;
		}
		strlcpy(addr.sun_path, path.c_str(), sizeof(addr.sun_path));

		int fd = socket(AF_UNIX, SOCK_STREAM, 0);
		if(fd == -1)
		{
			os_log_error(ipc_log(), "socket(): %{public}s", strerror(errno));
			return;
		}

		unlink(path.c_str()); // Left from a previous process with our pid
		if(bind(fd, (sockaddr*)&addr, sizeof(addr)) == -1 || chmod(path.c_str(), S_IRUSR|S_IWUSR) == -1 || listen(fd, SOMAXCONN) == -1)
		{
			os_log_error(ipc_log(), "Unable to listen on %{public}s: %{public}s", path.c_str(), strerror(errno));
			::close(fd);
			unlink(path.c_str());
			return;
		}
		fcntl(fd, F_SETFD, FD_CLOEXEC);

		{
			std::lock_guard<std::mutex> lock(socket_paths_mutex());
			static std::once_flag flag;
			std::call_once(flag, []{ atexit(&remove_socket_paths); });
			socket_paths().insert(path);
		}

		_listener = std::make_shared<listener_t>(fd, handler);
		_path     = path;
	}

	server_t::~server_t ()
	{
		_listener.reset();
		if(!_path.empty())
		{
			unlink(_path.c_str());
			std::lock_guard<std::mutex> lock(socket_paths_mutex());
			socket_paths().erase(_path);
		}
	}

	// ==========
	// = Client =
	// ==========

	int connect (std::string const& path)
	{
		struct sockaddr_un addr = { 0, AF_UNIX };
		if(path.size() >= sizeof(addr.sun_path))
		{
			errno = ENAMETOOLONG;
			return -1;
		}
		strlcpy(addr.sun_path, path.c_str(), sizeof(addr.sun_path));

		int fd = socket(AF_UNIX, SOCK_STREAM, 0);
		if(fd == -1)
			return -1;

		if(::connect(fd, (sockaddr*)&addr, sizeof(addr)) == -1)
		{
			int err = errno;
			::close(fd);
			errno = err;
			return -1;
		}

		set_no_sigpipe(fd);
		fcntl(fd, F_SETFD, FD_CLOEXEC);
		return fd;
	}

	bool send (int fd, id plist, std::string* error)
	{
		NSData* message = encode(plist, error);
		if(message && !write_all(fd, (char const*)message.bytes, message.length))
		{
			if(error)
				*error = strerror(errno);
			return false;
		}
		return message != nil;
	}

	id receive (int fd, std::string* error)
	{
		if(error)
			error->clear();

		bool eof;
		uint32_t length;
		if(!read_all(fd, (char*)&length, sizeof(length), &eof))
		{
			if(error && !eof)
				*error = "connection lost";
			return nil;
		}

		length = ntohl(length);
		if(length > kMaxMessageSize)
		{
			if(error)
				*error = "message too large";
			return nil;
		}

		std::vector<char> buffer(length);
		if(!read_all(fd, buffer.data(), length, &eof))
		{
			if(error)
				*error = "connection lost";
			return nil;
		}
		return decode(buffer.data(), length, error);
	}
}
