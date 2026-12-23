# frozen_string_literal: true

require "fileutils"

class RubyBuilder
  # A program that embeds the ruby, in miniature, which names the CA
  # certificate file the ruby's OpenSSL trusts with
  # ruby_embed_ssl_cert_file (outfit-rb/patches'
  # ruby-embed-ssl-cert-file.patch), and runs a script (SCRIPT) that fails
  # unless OpenSSL trusts that file and not the one in SSL_CERT_FILE.
  # Each recipe compiles it against the finished ruby, with the compiler
  # an app's build on that platform uses, so that no ruby is archived
  # whose embedders can't name their CA file. The certificates are made
  # afresh by the script, and no connection is made: a store that
  # verifies a certificate issued by the named authority trusts it as a
  # TLS connection would.
  #
  # An opt-in ruby made of the default ruby's files (DefaultCopy) is not
  # checked again: the default ruby's build checked those files.
  class Embedder
    # The variable the program sets.
    VARIABLE = "ruby_embed_ssl_cert_file"

    # The program: it names the file in its first argument as the CA file,
    # then starts Ruby with the rest as Ruby's main.c starts it
    # (ruby_sysinit, ruby_init, ruby_options, and ruby_run_node). It takes its arguments after ruby_sysinit, which on
    # Windows reads them again from the command line. It compiles only where
    # Ruby's headers alone give rb_len_t the width of a pointer, which it has
    # in every ruby: an app's build gets none of the flags in rbconfig.rb, so
    # a width that only a flag gave would leave the app with another.
    SOURCE = <<~C
      #include <ruby.h>

      RUBY_EXTERN const char *#{VARIABLE};
      _Static_assert(sizeof(rb_len_t) == sizeof(void *), "Ruby's headers don't give rb_len_t the width of a pointer");

      int
      main(int argc, char **argv)
      {
          ruby_sysinit(&argc, &argv);
          if (argc < 3)
              return 2;
          #{VARIABLE} = argv[1];
          argv[1] = argv[0];
          argc--;
          argv++;
          {
              RUBY_INIT_STACK;
              ruby_init();
              return ruby_run_node(ruby_options(argc, argv));
          }
      }
    C

    # Ruby that defines certificate(name, issuer = nil), for a script
    # that requires openssl first: a certificate for +name+ and its key,
    # an authority's, which signs itself, or with +issuer+ (a certificate
    # and its key) a server's, which the issuer signs.
    CERTIFICATE = <<~RUBY
      def certificate(name, issuer = nil)
        key = OpenSSL::PKey::EC.generate("prime256v1")
        cert = OpenSSL::X509::Certificate.new
        cert.version = 2
        cert.serial = 1
        cert.subject = OpenSSL::X509::Name.new([["CN", name]])
        cert.issuer = issuer ? issuer.first.subject : cert.subject
        cert.public_key = key
        cert.not_before = Time.now - 60
        cert.not_after = Time.now + 3600
        extensions = OpenSSL::X509::ExtensionFactory.new(issuer ? issuer.first : cert, cert)
        cert.add_extension(extensions.create_extension("basicConstraints", issuer ? "CA:FALSE" : "CA:TRUE", true))
        cert.add_extension(extensions.create_extension("keyUsage", issuer ? "digitalSignature" : "keyCertSign", true))
        cert.sign(issuer ? issuer.last : key, "SHA256")
        [cert, key]
      end
    RUBY

    # What the program runs in the ruby: it writes an authority of its own
    # into the file the program named, named.pem beside it, and another
    # into the file in SSL_CERT_FILE, and fails unless a store with
    # OpenSSL's default paths verifies a certificate the first issued and
    # not one the second issued.
    SCRIPT = "require \"openssl\"\n\n#{CERTIFICATE}\n" + <<~'RUBY'
      # __dir__ and File.realdirpath resolve symlinks, so a folder behind
      # one, such as a Mac's temporary folder, compares equal to itself.
      named = File.realdirpath("named.pem", __dir__)
      environment = ENV.fetch("SSL_CERT_FILE")
      # Before anything is written: in a ruby that ignores the variable,
      # the constant holds OpenSSL's own default file, which a build that
      # runs as root, as in CI's containers, could overwrite.
      default = begin
        File.realdirpath(OpenSSL::X509::DEFAULT_CERT_FILE)
      rescue SystemCallError
        # A default file in a folder that doesn't exist is not the named one.
        File.expand_path(OpenSSL::X509::DEFAULT_CERT_FILE)
      end
      unless default == named
        raise "OpenSSL::X509::DEFAULT_CERT_FILE is #{OpenSSL::X509::DEFAULT_CERT_FILE}, not #{named}, the file the program named"
      end

      program_authority = certificate("Named by the program")
      environment_authority = certificate("In SSL_CERT_FILE")
      File.write(named, program_authority.first.to_pem)
      File.write(environment, environment_authority.first.to_pem)
      store = OpenSSL::X509::Store.new
      store.set_default_paths
      unless store.verify(certificate("server", program_authority).first)
        raise "OpenSSL does not trust #{named}, the file the program named: #{store.error_string}"
      end
      raise "OpenSSL trusts #{environment}, the file in SSL_CERT_FILE" if store.verify(certificate("server", environment_authority).first)

      puts "A program that embeds the ruby names the CA certificate file its OpenSSL trusts"
    RUBY

    # +folder+ is the folder the program is written, compiled, and run in,
    # and +program+ the name of its executable there.
    def initialize(folder, program: "embedder")
      @folder = folder
      @program = program
    end

    # The executable a recipe compiles from #write's source.
    def program
      File.join(@folder, @program)
    end

    # Writes the program's source and its script into the folder, emptied
    # first, and returns the source's path.
    def write
      FileUtils.rm_rf(@folder)
      FileUtils.mkdir_p(@folder)
      File.binwrite(file("script.rb"), SCRIPT)
      File.binwrite(file("embedder.c"), SOURCE)
      file("embedder.c")
    end

    # Runs the program with +builder+ (RubyBuilder#run), naming one file
    # to it and another in SSL_CERT_FILE, with +env+ besides. Raises
    # unless the ruby's OpenSSL trusts the file the program named alone.
    def run(builder, env = {})
      builder.run({ "SSL_CERT_FILE" => file("environment.pem"), **env }, program, file("named.pem"), file("script.rb"), chdir: @folder)
    end

    # The options that put the headers of the Ruby installed at +root+ on
    # the include path: include/ruby-ABI (RubyBuilder.ruby_headers), and
    # the folder in it that holds the platform's ruby/config.h.
    def self.include_options(root)
      headers = RubyBuilder.ruby_headers(root)
      found = Dir.glob("*/ruby/config.h", base: headers)
      raise "#{headers} holds no one platform's ruby/config.h: #{found.join(', ')}" unless found.size == 1

      ["-I#{headers}", "-I#{File.join(headers, found.first.to_s.split('/').first.to_s)}"]
    end

    private def file(name)
      File.join(@folder, name)
    end
  end
end
