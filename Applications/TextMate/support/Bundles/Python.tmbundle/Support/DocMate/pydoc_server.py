"""
pydoc_server.py «port» «timeout»

Serves pydoc’s HTML documentation on localhost:«port» until no request has
been made for «timeout» seconds.
"""

import pydoc
import sys
import time


def serve(port, timeout):
    last_request = [time.time()]

    def handler(url, content_type="text/html"):
        last_request[0] = time.time()
        return pydoc._url_handler(url, content_type)

    server = pydoc._start_server(handler, hostname="localhost", port=port)
    if server.error:
        sys.exit("pydoc server: %s" % server.error)
    try:
        while server.serving and time.time() < last_request[0] + timeout:
            time.sleep(1)
    finally:
        if server.serving:
            server.stop()


if __name__ == "__main__":
    serve(int(sys.argv[1]), int(sys.argv[2]))
