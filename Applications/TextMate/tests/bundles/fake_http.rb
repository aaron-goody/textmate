# A minimal HTTP/1.1 server on 127.0.0.1 for tests of bundle commands that
# talk to web services, so that they never reach the real network.
#
#   server = FakeHTTPServer.new { |req| [ 200, { 'Content-Type' => 'application/json' }, '[]' ] }
#   server.url        # => "http://127.0.0.1:«port»"
#   server.requests   # => [ #<struct method="GET", path="/…", headers={…}, body=""> ]
#   server.stop
require 'socket'
require 'uri'

class FakeHTTPServer
  Request = Struct.new(:method, :path, :headers, :body) do
    def query
      URI.decode_www_form(path.split('?', 2)[1].to_s).to_h
    end
  end

  attr_reader :url

  def initialize (&handler)
    @handler, @requests, @mutex = handler, [], Mutex.new
    @server = TCPServer.new('127.0.0.1', 0)
    @url = "http://127.0.0.1:#{@server.addr[1]}"
    @thread = Thread.new { loop { Thread.new(@server.accept) { |sock| serve(sock) } } rescue nil }
  end

  def requests
    @mutex.synchronize { @requests.dup }
  end

  def stop
    @server.close
    @thread.kill.join
  end

  private

  def serve (sock)
    method, path = sock.gets.to_s.split(' ')
    return if method.nil?
    headers = {}
    while (line = sock.gets) && line != "\r\n"
      key, value = line.chomp.split(':', 2)
      headers[key.downcase] = value.to_s.strip
    end
    body = sock.read(headers['content-length'].to_i).to_s
    request = Request.new(method, path, headers, body)
    @mutex.synchronize { @requests << request }

    status, response_headers, content = @handler.call(request)
    content = content.to_s.b
    response_headers = { 'Content-Type' => 'text/html; charset=utf-8', 'Content-Length' => content.bytesize, 'Connection' => 'close' }.merge(response_headers || {})
    sock.write("HTTP/1.1 #{status} Fake\r\n" + response_headers.map { |k, v| "#{k}: #{v}\r\n" }.join + "\r\n" + content)
  rescue => e
    warn "FakeHTTPServer: #{e.class}: #{e.message}"
  ensure
    sock.close rescue nil
  end
end
