#ifndef IPC_H_6Q2V9K1M
#define IPC_H_6Q2V9K1M

// Property lists over Unix domain sockets, between TextMate (or one of its
// plug-ins) and the tools bundle commands run (tm_dialog, commit, …): this
// replaces NSConnection (Distributed Objects), deprecated since macOS 10.13.
//
// A message is a 32 bit big-endian length followed by a binary property
// list. Plain C++ (with Objective-C objects as values): plug-ins link this
// too, and an Objective-C class defined in both a plug-in and the app is
// ambiguous at runtime.

namespace ipc
{
	struct connection_t
	{
		virtual ~connection_t () { }

		// Any thread. Returns false (and logs) if the value is not a property list.
		virtual bool reply (id plist) = 0;
		// Any thread. No more requests are read; the peer sees end-of-file.
		virtual void close () = 0;
		// Main thread. Called once on the main run loop when the peer goes away
		// (also when added after that); not called after close().
		virtual void on_disconnect (std::function<void()> const& callback) = 0;
	};

	typedef std::shared_ptr<connection_t> connection_ptr;

	struct server_t
	{
		// Listens on «per-user temporary folder»/«name». The handler runs on the
		// main run loop in its common modes (so also during modal sessions), one
		// call per request, in order per connection. Containers are mutable.
		server_t (std::string const& name, std::function<void(connection_ptr, id)> const& handler);
		~server_t ();

		std::string const& path () const { return _path; } // empty if the socket could not be set up

	private:
		struct listener_t;
		std::shared_ptr<listener_t> _listener;
		std::string _path;
	};

	// «per-user temporary folder»/«name», where a server_t named «name» listens
	std::string socket_path (std::string const& name);

	// Client side, blocking. connect() returns -1 (errno set) on failure.
	int connect (std::string const& path);
	bool send (int fd, id plist, std::string* error = nullptr);
	id receive (int fd, std::string* error = nullptr); // nil on end-of-file (error empty) or failure; containers are mutable
}

#endif /* end of include guard: IPC_H_6Q2V9K1M */
