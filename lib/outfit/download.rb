# frozen_string_literal: true

require "digest"
require "fileutils"
require "net/http"
require "openssl"
require "uri"
require_relative "error"

module Outfit
  module Download
    REDIRECTS = 5

    WAITS = [2, 4, 8].freeze

    class Unsuccessful < Error
      attr_reader :status

      def initialize(message, status)
        super(message)
        @status = status
      end
    end

    class Refused < Unsuccessful; end

    class Missing < Unsuccessful; end

    class Unavailable < Unsuccessful; end

    class Unreachable < Error; end

    class Stalled < Unreachable; end

    class Pace < Data.define(:bytes, :seconds, :report); end

    PACE = Pace.new(bytes: 10_000, seconds: 30, report: 15)

    class Mismatch < Error
      attr_reader :actual

      attr_reader :expected

      def initialize(message, actual:, expected:)
        super(message)
        @actual = actual
        @expected = expected
      end
    end

    def self.read(url, waits: [], log: nil, env: ENV)
      again(waits, log) do
        body = +""
        get(url, env:) { |response| response.read_body { |chunk| body << chunk } }
        body
      end
    end

    def self.save(url, to:, sha256:, credentials: nil, waits: WAITS, log: nil, pace: PACE, env: ENV)
      FileUtils.mkdir_p(File.dirname(to))
      locked(to, log) do
        next if File.file?(to) && Digest::SHA256.file(to).hexdigest == sha256.downcase

        partial = "#{to}.part"
        begin
          verify(url, again(waits, log) { stream(url, partial, credentials, pace, log, env) }, sha256)
          File.rename(partial, to)
        ensure
          FileUtils.rm_f(partial)
        end
      end
      to
    end

    private_class_method def self.locked(to, log) # :nodoc:
      File.open("#{to}.lock", File::RDWR | File::CREAT, 0o644) do |lock|
        unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          log&.puts "waiting for another download of #{File.basename(to)} to finish"
          lock.flock(File::LOCK_EX)
        end
        yield
      end
    end

    private_class_method def self.stream(url, partial, credentials, pace, log, env) # :nodoc:
      digest = Digest::SHA256.new
      File.open(partial, "wb") do |file|
        get(url, credentials:, pace:, env:) do |response|
          meter = Meter.new(url, pace, response.content_length, log)
          response.read_body do |chunk|
            digest << chunk
            file.write(chunk)
            meter.add(chunk.bytesize)
          end
        end
      end
      digest.hexdigest
    end

    private_class_method def self.again(waits, log) # :nodoc:
      tries = 1
      begin
        yield
      rescue Unavailable, Unreachable => e
        wait = waits[tries - 1]
        raise unless wait

        tries += 1
        log&.puts "#{e.message}; trying again in #{wait} seconds (#{tries} of #{waits.size + 1})"
        sleep(wait)
        retry
      end
    end

    private_class_method def self.verify(url, actual, expected) # :nodoc:
      return if actual == expected.downcase

      raise Mismatch.new("#{url} has SHA-256 #{actual}, but #{expected} was expected. " \
        "The file changed since it was pinned, or the download was damaged; nothing was saved.",
        actual:, expected: expected.downcase)
    end

    private_class_method def self.get(url, redirects = REDIRECTS, credentials: nil, pace: PACE, env: ENV, &block) # :nodoc:
      uri = URI(url)
      host = uri.host
      raise Error, "#{url} is not an http or https URL" unless uri.is_a?(URI::HTTP) && host && !host.empty?

      proxy = proxy_for(uri, env)
      Net::HTTP.start(host, uri.port, proxy&.hostname, proxy&.port, proxy&.user, proxy&.password,
        use_ssl: uri.scheme == "https", ignore_eof: false, read_timeout: pace.seconds) do |http|
        request = Net::HTTP::Get.new(uri.request_uri)
        if credentials
          user, password = login(credentials)
          request.basic_auth(user, password)
        end
        http.request(request) do |response|
          case response
          when Net::HTTPSuccess then block.call(response)
          when Net::HTTPRedirection then follow(uri, response["location"].to_s, redirects, credentials, pace, env, &block)
          when Net::HTTPUnauthorized, Net::HTTPForbidden
            raise Refused.new("could not download #{url}: #{response.code} #{response.message}", response.code.to_i)
          when Net::HTTPNotFound, Net::HTTPGone
            raise Missing.new("could not download #{url}: #{response.code} #{response.message}", response.code.to_i)
          else raise status_error(url, response)
          end
        end
      end
    rescue SystemCallError, IOError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => e
      raise Unreachable, "could not download #{url}: #{e.message}"
    end

    private_class_method def self.proxy_for(uri, env) # :nodoc:
      URI::HTTP.build(host: uri.host, port: uri.port).find_proxy(env)
    end

    private_class_method def self.status_error(url, response) # :nodoc:
      status = response.code.to_i
      kind = (status == 408 || status == 429 || status >= 500) ? Unavailable : Unsuccessful
      kind.new("could not download #{url}: #{response.code} #{response.message}", status)
    end

    private_class_method def self.follow(from, location, redirects, credentials, pace, env, &) # :nodoc:
      raise Error, "#{from} redirected more than #{REDIRECTS} times" if redirects.zero?

      to = from.merge(location)
      raise Error, "#{from} redirected from HTTPS to plain HTTP (#{to}); refusing" if from.scheme == "https" && to.scheme != "https"

      get(to.to_s, redirects - 1, credentials: (credentials if to.host == from.host && to.port == from.port), pace:, env:, &)
    end

    private_class_method def self.login(credentials) # :nodoc:
      user, password = credentials.split(":", 2)
      [URI.decode_www_form_component(user.to_s), URI.decode_www_form_component(password.to_s)]
    end
  end
end
require_relative "download/meter"
