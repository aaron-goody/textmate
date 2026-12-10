#import <ipc/ipc.h>

// Runs the main run loop (where requests are handled) until the client is done
static void run_until (std::atomic<bool> const& done)
{
	for(NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:10]; !done && [deadline timeIntervalSinceNow] > 0; )
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
}

static std::string unique_name ()
{
	return "ipc-test-" + std::to_string(getpid()) + "-" + std::to_string(arc4random());
}

void test_request_and_reply ()
{
	std::string const name = unique_name();
	ipc::server_t server(name, [](ipc::connection_ptr connection, id request){
		NSMutableDictionary* reply = request; // Containers arrive mutable
		reply[@"echo"] = @YES;
		connection->reply(reply);
	});
	OAK_ASSERT_EQ(server.path(), ipc::socket_path(name));

	std::atomic<bool> done = false;
	id reply1, reply2;
	std::string const path = server.path();
	std::thread client([&]{
		int fd = ipc::connect(path);
		if(fd != -1)
		{
			// Two requests on one connection, the second larger than a socket buffer
			if(ipc::send(fd, @{ @"n": @1 }))
				reply1 = ipc::receive(fd);
			if(ipc::send(fd, @{ @"n": @2, @"data": [@"" stringByPaddingToLength:300000 withString:@"x" startingAtIndex:0] }))
				reply2 = ipc::receive(fd);
			close(fd);
		}
		done = true;
	});
	run_until(done);
	client.join();

	OAK_ASSERT_EQ([reply1[@"n"] intValue], 1);
	OAK_ASSERT([reply1[@"echo"] boolValue]);
	OAK_ASSERT_EQ([reply2[@"n"] intValue], 2);
	OAK_ASSERT_EQ([reply2[@"data"] length], 300000);
}

void test_disconnect_callback ()
{
	std::atomic<bool> disconnected = false;
	ipc::server_t server(unique_name(), [&](ipc::connection_ptr connection, id request){
		connection->on_disconnect([&]{ disconnected = true; });
		connection->reply(@{ });
	});

	std::string const path = server.path();
	std::thread client([&]{
		int fd = ipc::connect(path);
		if(fd != -1)
		{
			ipc::send(fd, @{ });
			ipc::receive(fd);
			close(fd); // The server should notice
		}
	});
	run_until(disconnected);
	client.join();
	OAK_ASSERT(disconnected);
}

void test_server_close ()
{
	ipc::server_t server(unique_name(), [](ipc::connection_ptr connection, id request){
		connection->reply(@{ @"ok": @YES });
		connection->close();
	});

	std::atomic<bool> done = false;
	id reply, afterClose = @"unset";
	std::string error = "unset";
	std::string const path = server.path();
	std::thread client([&]{
		int fd = ipc::connect(path);
		if(fd != -1)
		{
			ipc::send(fd, @{ });
			reply = ipc::receive(fd);
			afterClose = ipc::receive(fd, &error); // End-of-file: nil, no error
			close(fd);
		}
		done = true;
	});
	run_until(done);
	client.join();

	OAK_ASSERT([reply[@"ok"] boolValue]);
	OAK_ASSERT(afterClose == nil);
	OAK_ASSERT_EQ(error, "");
}

void test_not_a_property_list ()
{
	OAK_ASSERT(!ipc::send(-1, @{ @"null": NSNull.null }));
}

void test_connect_failure ()
{
	OAK_ASSERT_EQ(ipc::connect("/nonexistent/socket"), -1);
}

void test_socket_removed ()
{
	std::string path;
	{
		ipc::server_t server(unique_name(), [](ipc::connection_ptr, id){ });
		path = server.path();
		OAK_ASSERT_EQ(access(path.c_str(), F_OK), 0);
	}
	OAK_ASSERT_EQ(access(path.c_str(), F_OK), -1);
}
