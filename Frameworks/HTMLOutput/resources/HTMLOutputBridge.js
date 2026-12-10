// The ‘TextMate’ object for HTML output (bundle commands, local files). Native side: HOJSBridge.mm.
//
//   TextMate.system(command, handler)  Runs ‘command’ with /bin/sh. Without a handler (null) it
//                                       waits and returns { outputString, errorString, status }.
//                                       With one it returns at once; see asyncSystem below.
//   TextMate.log(message)               Writes ‘message’ to the system log.
//   TextMate.open(path, options)        Opens ‘path’ in TextMate; options: a line number or a
//                                       selection string such as "3:5-4".
//   TextMate.isBusy, TextMate.progress  Drive the spinner and progress shown in the status bar.
(function () {
	if(window.TextMate || location.protocol !== 'file:' || !(window.webkit && window.webkit.messageHandlers.TextMate))
		return;

	const post = (message) => window.webkit.messageHandlers.TextMate.postMessage(message);

	// Runs while the page waits: a synchronous request, answered once the command has finished
	function syncSystem (command) {
		const request = new XMLHttpRequest();
		request.open('POST', 'tm-bridge://system', false);
		request.send(JSON.stringify({ command: String(command) }));
		const res = request.status === 200 ? JSON.parse(request.responseText) : { outputString: '', errorString: request.responseText, status: -1 };
		return {
			outputString: res.outputString,
			errorString:  res.errorString,
			status:       res.status,
			cancel () { }, write () { }, close () { },
		};
	}

	// Returns an object whose outputString/errorString grow as the command writes. Setting
	// onreadoutput/onreaderror calls them with each new piece of output (outputString/errorString
	// then hold just that piece). The handler gets the object when the command exits; status is
	// its exit status. write(string) writes to its standard input, close() closes that, cancel()
	// interrupts the command.
	const commands = new Map();
	let nextIdentifier = 1;

	function asyncSystem (command, handler) {
		const identifier = nextIdentifier++;
		const handlers = { output: null, error: null };
		const object = {
			outputString: '',
			errorString:  '',
			status:       0,
			get onreadoutput () { return handlers.output; },
			set onreadoutput (fn) { handlers.output = fn; if(fn) fn.call(fn, object.outputString); },
			get onreaderror () { return handlers.error; },
			set onreaderror (fn) { handlers.error = fn; if(fn) fn.call(fn, object.errorString); },
			cancel () { commands.delete(identifier); post({ action: 'cancel', identifier }); },
			write (string) { post({ action: 'write', identifier, string: String(string) }); },
			close () { post({ action: 'close', identifier }); },
		};
		commands.set(identifier, { object, handlers, handler });
		post({ action: 'system', identifier, command: String(command) });
		return object;
	}

	let isBusy = false, progress = 0;
	window.TextMate = {
		system (command, handler) {
			return handler == null ? syncSystem(command) : asyncSystem(command, handler);
		},
		log (message) {
			post({ action: 'log', message: String(message) });
		},
		open (path, options) {
			post({ action: 'open', path: String(path), options: options == null ? null : options });
		},
		get isBusy () { return isBusy; },
		set isBusy (flag) { isBusy = !!flag; post({ action: 'busy', value: isBusy }); },
		get progress () { return progress; },
		set progress (value) { progress = Number(value); post({ action: 'progress', value: progress }); },

		// Called by HOJSBridge: ‘type’ is output, error or exit
		_commandEvent (identifier, type, value) {
			const command = commands.get(identifier);
			if(!command)
				return;

			const { object, handlers, handler } = command;
			if(type === 'exit') {
				commands.delete(identifier);
				object.status = value;
				if(typeof handler === 'function')
					handler.call(handler, object);
			} else {
				const key = type === 'output' ? 'outputString' : 'errorString';
				const fn = handlers[type];
				object[key] = fn ? value : object[key] + value;
				if(fn)
					fn.call(fn, value);
			}
		},
	};
})();
