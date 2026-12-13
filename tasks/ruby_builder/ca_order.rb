# frozen_string_literal: true

require "fileutils"

class RubyBuilder
  # The order in which every ruby's OpenSSL takes the CA certificates it
  # trusts by default (outfit-rb/patches#14): the file in SSL_CERT_FILE or
  # the folder in SSL_CERT_DIR, when either is set; otherwise the first of
  # COMPUTER_FILES that the process can read, on each platform whose ruby
  # looks at the computer's files; otherwise the ruby's own file. The ruby
  # runs SCRIPT once for each of KINDS, each with its own environment,
  # since openssl.rb reads the environment once, as Ruby loads it, and the
  # script fails unless OpenSSL trusts what the order gives. A desktop
  # ruby's build runs it with the ruby's bin/ruby (#run), and a phone's
  # check in the app that runs ruby/spec (RubySpec::Phone), the one place
  # a phone's ruby runs before its release.
  class CaOrder
    # The computer's CA certificate files, in the order the ruby looks for
    # them (outfit-rb/patches' openssl/3.5/system-default-cert-paths.patch).
    COMPUTER_FILES = %w[/etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem /etc/ssl/cert.pem].freeze

    # The runs of SCRIPT: with neither variable set, with a file in
    # SSL_CERT_FILE, and with a folder in SSL_CERT_DIR.
    KINDS = %w[default file folder].freeze

    # What the ruby runs, with the run's kind, the ruby's own CA file,
    # "computer" for a ruby that looks at the computer's files or "bundle"
    # for one that doesn't, the folder to write the run's authorities in,
    # and the computer's files as its arguments. It fails unless OpenSSL
    # trusts, by default: in a run of "default", the first of the
    # computer's files the process can read, which OpenSSL's
    # DEFAULT_CERT_FILE names and openssl.rb leaves SSL_CERT_FILE unset
    # for, or else the ruby's file, which openssl.rb sets SSL_CERT_FILE to,
    # and in a ruby that doesn't look at the computer's files, none of the
    # certificates of those files that the ruby's file lacks; in a run of
    # "file", an authority written into the file in SSL_CERT_FILE; and in a
    # run of "folder", one written into the folder in SSL_CERT_DIR, with
    # SSL_CERT_FILE left unset.
    SCRIPT = "require \"fileutils\"\nrequire \"openssl\"\n\n#{Embedder::CERTIFICATE}\n" + <<~'RUBY'
      kind, bundle, looks, folder, *computer_files = ARGV
      FileUtils.mkdir_p(folder)

      def trusted?(certificate)
        store = OpenSSL::X509::Store.new
        store.set_default_paths
        store.verify(certificate)
      end

      def certificates(path) = OpenSSL::X509::Certificate.load_file(path)

      case kind
      when "default"
        readable = computer_files.select { |path| File.readable?(path) }
        computer = readable.first if looks == "computer"
        set = ENV["SSL_CERT_FILE"]
        if computer
          raise "openssl.rb set SSL_CERT_FILE to #{set}, where the computer has #{computer}" if set
          unless File.identical?(OpenSSL::X509::DEFAULT_CERT_FILE, computer)
            raise "OpenSSL::X509::DEFAULT_CERT_FILE is #{OpenSSL::X509::DEFAULT_CERT_FILE}, not #{computer}, the computer's first file"
          end
        elsif !(set && File.exist?(set) && File.identical?(set, bundle))
          raise "SSL_CERT_FILE is #{set.inspect} after require \"openssl\", not the ruby's file, #{bundle}"
        end
        expected = computer || bundle
        now = Time.now
        root = certificates(expected).find { |certificate| certificate.not_before <= now && now <= certificate.not_after }
        raise "#{expected} holds no certificate that is valid now" unless root
        raise "OpenSSL does not trust #{root.subject}, of #{expected}" unless trusted?(root)

        if computer
          puts "OpenSSL trusts #{expected}"
        else
          lacked = readable.flat_map { |path| certificates(path) }.map(&:to_der).uniq - certificates(bundle).map(&:to_der)
          wrong = lacked.map { |der| OpenSSL::X509::Certificate.new(der) }.find { |certificate| trusted?(certificate) }
          raise "OpenSSL trusts #{wrong.subject}, of the computer's files, which this ruby doesn't look at" if wrong

          puts "OpenSSL trusts #{expected}, and none of the #{lacked.size} certificates of the computer's files that it lacks"
        end
      when "file"
        named = File.join(folder, "named.pem")
        raise "SSL_CERT_FILE is #{ENV['SSL_CERT_FILE'].inspect} after require \"openssl\", not #{named}" unless ENV["SSL_CERT_FILE"] == named

        authority = certificate("In SSL_CERT_FILE")
        File.write(named, authority.first.to_pem)
        raise "OpenSSL does not trust #{named}, the file in SSL_CERT_FILE" unless trusted?(certificate("server", authority).first)

        puts "OpenSSL trusts #{named}, the file in SSL_CERT_FILE"
      when "folder"
        certs = File.join(folder, "certs")
        raise "openssl.rb set SSL_CERT_FILE to #{ENV['SSL_CERT_FILE']}, where SSL_CERT_DIR names #{certs}" if ENV["SSL_CERT_FILE"]

        authority = certificate("In SSL_CERT_DIR")
        FileUtils.mkdir_p(certs)
        File.write(File.join(certs, format("%08x.0", authority.first.subject.hash)), authority.first.to_pem)
        raise "OpenSSL does not trust #{certs}, the folder in SSL_CERT_DIR" unless trusted?(certificate("server", authority).first)

        puts "OpenSSL trusts #{certs}, the folder in SSL_CERT_DIR"
      else
        raise "no run of kind #{kind.inspect}"
      end
    RUBY

    # +folder+ is where the runs write their authorities, and +script+
    # where SCRIPT is, as the ruby sees each.
    def initialize(folder, script: File.join(folder, "script.rb"))
      @folder = folder
      @script = script
    end

    # The environment and arguments of the ruby's run of SCRIPT for
    # +kind+, for a ruby whose own CA file is +bundle+, and that looks at
    # the computer's files when +computer+ is true. A variable whose value
    # is nil is one the run leaves unset.
    def launch(kind, bundle:, computer:)
      env = {
        "SSL_CERT_FILE" => (File.join(@folder, "named.pem") if kind == "file"),
        "SSL_CERT_DIR" => (File.join(@folder, "certs") if kind == "folder"),
      }
      [env, [@script, kind, bundle, computer ? "computer" : "bundle", @folder, *COMPUTER_FILES]]
    end

    # Writes SCRIPT into its folder, emptied first, and runs it with
    # +ruby+, the ruby's program, for each kind, with +builder+
    # (RubyBuilder#run) and +env+ besides. Raises at the first run that
    # fails.
    def run(builder, ruby, bundle:, computer:, env: {})
      FileUtils.rm_rf(@folder)
      FileUtils.mkdir_p(@folder)
      File.binwrite(@script, SCRIPT)
      KINDS.each do |kind|
        variables, arguments = launch(kind, bundle:, computer:)
        builder.run(env.merge(variables), ruby, *arguments, chdir: @folder)
      end
    end
  end
end
