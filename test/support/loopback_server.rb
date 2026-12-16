# frozen_string_literal: true

require "openssl"
require "socket"

# A real HTTP server on the loopback interface, serving a fixed table of
# routes, so Outfit::Download is tested through Net::HTTP itself.
# +requests+ lists the path of each request it got, +calls+ its
# method and path ("POST /path"), +bodies+ the body it sent, and +headers+
# the headers it sent, by lowercase name.
class LoopbackServer
  attr_reader :requests, :calls, :authorizations, :bodies, :headers

  # +routes+ is the table of paths (as a Hash, or written inline), each to
  # [status, headers, body], or to something whose call returns one, for a
  # route whose answer changes from one request to the next. A route's
  # own Content-Length wins over the body's, so a route can promise more
  # than it sends and close, as a connection broken off does. A body that
  # responds to +call+ is called with the connection once the headers are
  # sent, so a route can send its body slowly, or stop sending, as a
  # stalled server does. Each connection is served on a thread of its own,
  # so a stalled one holds up no other. With +credentials+
  # ("user:password"), every request without that HTTP Basic login gets
  # 401, as a credentialed gem server answers. With +tls+, an
  # OpenSSL::SSL::SSLContext, it serves HTTPS, and a client that refuses
  # its certificate gets no answer.
  def initialize(routes = {}, credentials: nil, tls: nil, **inline)
    @routes = inline.empty? ? routes : routes.merge(inline)
    @credentials = credentials
    @tls = tls
    @authorizations = []
    @server = TCPServer.new("127.0.0.1", 0)
    @requests = []
    @calls = []
    @bodies = []
    @headers = []
    @clients = []
    @thread = Thread.new { loop { serve_on_its_own(@server.accept) } }
  end

  def url(path)
    "#{@tls ? 'https' : 'http'}://127.0.0.1:#{@server.addr[1]}#{path}"
  end

  def stop
    @thread.kill
    @clients.each(&:kill)
    @server.close
  end

  private def login
    "Basic #{[@credentials.to_s].pack('m0')}"
  end

  private def serve_on_its_own(client)
    @clients << Thread.new { serve(client) }
  end

  private def serve(socket)
    client = secured(socket)
    verb, path = client.gets.to_s.split
    path = path.to_s
    @calls << "#{verb} #{path}"
    @requests << path
    authorization = nil
    length = 0
    sent = {}
    while (line = client.gets.to_s.chomp) && !line.empty?
      sent[line.split(": ", 2).first.downcase] = line.split(": ", 2).last
      authorization = line.split(": ", 2).last if line.downcase.start_with?("authorization:")
      length = Integer(line.split(": ", 2).last) if line.downcase.start_with?("content-length:")
    end
    @authorizations << authorization
    @headers << sent
    @bodies << client.read(length).to_s
    answer = @routes.fetch(path) { [404, {}, "missing"] }
    status, headers, body = answer.respond_to?(:call) ? answer.call : answer
    status, headers, body = [401, { "WWW-Authenticate" => "Basic realm=\"gems\"" }, "login"] if @credentials && authorization != login
    headers = { "Connection" => "close" }.merge(headers)
    headers = { "Content-Length" => body.bytesize.to_s }.merge(headers) unless body.respond_to?(:call)
    client.write("HTTP/1.1 #{status} X\r\n#{headers.map { |k, v| "#{k}: #{v}\r\n" }.join}\r\n")
    body.respond_to?(:call) ? body.call(client) : client.write(body)
  rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
    nil
  ensure
    (client || socket).close
  end

  # The TLS handshake happens here, on the connection's thread, so a
  # client that refuses the certificate ends its connection and not
  # the loop that accepts the next one.
  private def secured(socket)
    return socket unless @tls

    OpenSSL::SSL::SSLSocket.new(socket, @tls).tap { |client| client.sync_close = true }.accept
  end
end

# A server on the loopback interface that hangs up on every connection,
# so that a download from it fails at once. A port where nothing listens
# fails too, but Windows takes two seconds to give up on each try of one.
class HangUpServer
  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @thread = Thread.new { loop { @server.accept.close } }
  end

  def url(path)
    "http://127.0.0.1:#{@server.addr[1]}#{path}"
  end

  def stop
    @thread.kill
    @server.close
  end
end
