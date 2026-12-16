# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/ruby_builder"
require "open3"
require "rbconfig"

# The script that a program embedding a ruby runs in the ruby's build
# (RubyBuilder::Embedder::SCRIPT), run by the Ruby running these tests,
# whose openssl extension reads no ruby_embed_ssl_cert_file. With what
# ruby-embed-ssl-cert-file.patch changes stood in for, the script passes;
# with any of it missing, the script fails, so a ruby that ignores the
# variable fails its build.
class EmbedderScriptTest < Minitest::Test
  # OpenSSL::X509::DEFAULT_CERT_FILE as the patch sets it: the file the
  # program named.
  CONSTANT = <<~RUBY
    OpenSSL::X509.send(:remove_const, :DEFAULT_CERT_FILE)
    OpenSSL::X509.const_set(:DEFAULT_CERT_FILE, File.join(ARGV[0], "named.pem"))
  RUBY

  # OpenSSL::X509::Store#set_default_paths as the patch has it load the
  # named file in place of OpenSSL's default file, whatever SSL_CERT_FILE
  # holds.
  STORE = <<~RUBY
    OpenSSL::X509::Store.prepend(Module.new { def set_default_paths = add_file(OpenSSL::X509::DEFAULT_CERT_FILE) })
  RUBY

  # A store that loads the named file beside OpenSSL's default file,
  # whose path is in SSL_CERT_FILE.
  BESIDE = <<~RUBY
    OpenSSL::X509::Store.prepend(Module.new { def set_default_paths = super || add_file(OpenSSL::X509::DEFAULT_CERT_FILE) })
  RUBY

  # Runs the script after +prelude+, in a folder of its own under
  # +parent+, with SSL_CERT_FILE holding another file there, as
  # Embedder#run does, and returns what it wrote and whether it succeeded.
  def script(prelude, parent: Dir.tmpdir)
    Dir.mktmpdir(nil, parent) do |dir|
      RubyBuilder::Embedder.new(dir).write
      out, status = Open3.capture2e({ "SSL_CERT_FILE" => File.join(dir, "environment.pem") }, RbConfig.ruby, "-ropenssl", "-e",
        "#{prelude}\nload File.join(ARGV[0], 'script.rb')", dir)
      [out, status.success?]
    end
  end

  def test_the_script_passes_when_openssl_trusts_the_named_file_alone
    out, passed = script(CONSTANT + STORE)

    assert passed, out
    assert_includes out, "A program that embeds the ruby names the CA certificate file its OpenSSL trusts"
  end

  # Ruby's __dir__ resolves symlinks, as a Mac's /var/folders (behind
  # /private/var) shows, and the program names the folder as it was given.
  def test_the_script_passes_in_a_folder_behind_a_symlink
    Dir.mktmpdir do |real|
      link = File.join(real, "link")
      File.symlink(File.join(real, "target"), link)
      Dir.mkdir(File.join(real, "target"))
      out, passed = script(CONSTANT + STORE, parent: link)

      assert passed, out
    end
  end

  def test_the_script_fails_in_a_ruby_that_ignores_the_variable
    out, passed = script("")

    refute passed
    assert_match(/OpenSSL::X509::DEFAULT_CERT_FILE is .*, not .*named\.pem, the file the program named/, out)
  end

  def test_the_script_fails_in_a_ruby_whose_default_file_is_in_a_missing_folder
    out, passed = script(<<~RUBY)
      OpenSSL::X509.send(:remove_const, :DEFAULT_CERT_FILE)
      OpenSSL::X509.const_set(:DEFAULT_CERT_FILE, File.join(ARGV[0], "missing", "cert.pem"))
    RUBY

    refute passed
    assert_match(/OpenSSL::X509::DEFAULT_CERT_FILE is .*cert\.pem, not .*named\.pem, the file the program named/, out)
  end

  def test_the_script_fails_when_the_store_ignores_the_named_file
    out, passed = script(CONSTANT)

    refute passed
    assert_match(/OpenSSL does not trust .*named\.pem, the file the program named/, out)
  end

  def test_the_script_fails_when_the_store_also_trusts_ssl_cert_file
    out, passed = script(CONSTANT + BESIDE)

    refute passed
    assert_match(/OpenSSL trusts .*environment\.pem, the file in SSL_CERT_FILE/, out)
  end
end
