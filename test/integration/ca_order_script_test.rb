# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/ruby_builder"
require "open3"
require "openssl"
require "rbconfig"

# The script that each ruby runs in its build, or in a phone's check, to
# show the order in which its OpenSSL takes CA certificates
# (RubyBuilder::CaOrder::SCRIPT), run by the Ruby running these tests,
# whose openssl.rb sets nothing, with what outfit-rb/patches' changes to
# openssl.rb and OpenSSL do stood in for, in place of the computer's
# files a file of the test's own and a ruby's file of another.
class CaOrderScriptTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @bundle = authority_file("bundle.pem", "The ruby's file")
    @computer = authority_file("computer.pem", "The computer's file")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # openssl.rb as the patches for iOS and Windows have it, and as the
  # fallback has it on a computer with none of its files: the ruby's file
  # in SSL_CERT_FILE when neither variable is set. It stands in through
  # the process's environment, which every OpenSSL reads, where an
  # OpenSSL linked against another C runtime than the Ruby running the
  # tests, as on Windows, misses what Ruby sets in ENV.
  def bundled(env) = env.values.any? ? env : env.merge("SSL_CERT_FILE" => @bundle)

  # OpenSSL as system-default-cert-paths.patch makes it: its default file
  # is the computer's.
  def computer_default = <<~RUBY
    OpenSSL::X509.send(:remove_const, :DEFAULT_CERT_FILE)
    OpenSSL::X509.const_set(:DEFAULT_CERT_FILE, #{@computer.dump})
    OpenSSL::X509::Store.prepend(Module.new { def set_default_paths = super.then { add_file(OpenSSL::X509::DEFAULT_CERT_FILE) } })
  RUBY

  def test_a_ruby_that_looks_at_no_computer_file_trusts_its_own
    out, passed = script("default", "", computer: false, openssl_rb: true)

    assert passed, out
    assert_equal "OpenSSL trusts #{@bundle}, and none of the 1 certificates of the computer's files that it lacks\n", out
  end

  def test_a_ruby_that_leaves_ssl_cert_file_unset_fails
    out, passed = script("default", "", computer: false)

    refute passed
    assert_includes out, "SSL_CERT_FILE is nil after require \"openssl\", not the ruby's file, #{@bundle}"
  end

  # The iOS Simulator lets an app read the Mac's files, which no app on an
  # iPhone can.
  def test_a_ruby_that_trusts_the_computer_s_file_where_it_should_not_look_fails
    out, passed = script("default", computer_default, computer: false, openssl_rb: true)

    refute passed
    assert_includes out, "OpenSSL trusts /CN=The computer's file, of the computer's files, which this ruby doesn't look at"
  end

  def test_a_ruby_that_looks_at_the_computer_s_files_trusts_the_first
    out, passed = script("default", computer_default, computer: true)

    assert passed, out
    assert_equal "OpenSSL trusts #{@computer}\n", out
  end

  def test_a_ruby_whose_openssl_ignores_the_computer_s_file_fails
    out, passed = script("default", "", computer: true)

    refute passed
    assert_match(/OpenSSL::X509::DEFAULT_CERT_FILE is .*, not #{Regexp.escape(@computer)}, the computer's first file/, out)
  end

  def test_a_ruby_that_sets_its_own_file_where_the_computer_has_one_fails
    out, passed = script("default", computer_default, computer: true, openssl_rb: true)

    refute passed
    assert_includes out, "openssl.rb set SSL_CERT_FILE to #{@bundle}, where the computer has #{@computer}"
  end

  def test_the_file_in_ssl_cert_file_comes_first
    out, passed = script("file", "", computer: false, openssl_rb: true)

    assert passed, out
    assert_equal "OpenSSL trusts #{File.join(@dir, 'run', 'named.pem')}, the file in SSL_CERT_FILE\n", out
  end

  def test_the_folder_in_ssl_cert_dir_comes_first
    out, passed = script("folder", "", computer: false, openssl_rb: true)

    assert passed, out
    assert_equal "OpenSSL trusts #{File.join(@dir, 'run', 'certs')}, the folder in SSL_CERT_DIR\n", out
  end

  # A ruby that points OpenSSL at its own file whatever SSL_CERT_DIR
  # names.
  def test_a_ruby_that_sets_its_own_file_beside_ssl_cert_dir_fails
    out, passed = script("folder", %(ENV["SSL_CERT_FILE"] = #{@bundle.dump}\n), computer: false)

    refute passed
    assert_includes out, "openssl.rb set SSL_CERT_FILE to #{@bundle}, where SSL_CERT_DIR names"
  end

  def test_a_run_of_no_kind_fails
    out, passed = script("other", "", computer: false)

    refute passed
    assert_includes out, "no run of kind \"other\""
  end

  # Writes an authority named +name+ into the file +file+ of the test's
  # folder, and returns its path.
  private def authority_file(file, name)
    key = OpenSSL::PKey::EC.generate("prime256v1")
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = 1
    certificate.subject = certificate.issuer = OpenSSL::X509::Name.new([["CN", name]])
    certificate.public_key = key
    certificate.not_before = Time.now - 60
    certificate.not_after = Time.now + 3600
    extensions = OpenSSL::X509::ExtensionFactory.new(certificate, certificate)
    certificate.add_extension(extensions.create_extension("basicConstraints", "CA:TRUE", true))
    certificate.add_extension(extensions.create_extension("keyUsage", "keyCertSign", true))
    certificate.sign(key, "SHA256")
    File.join(@dir, file).tap { |path| File.write(path, certificate.to_pem) }
  end

  # Runs the script's run of +kind+ after +prelude+, which stands in for
  # what OpenSSL's patches do, with the environment and arguments
  # RubyBuilder::CaOrder#launch gives, as openssl.rb leaves it when
  # +openssl_rb+ is true (#bundled), the test's file in place
  # of the computer's, and returns what it wrote and whether it passed.
  private def script(kind, prelude, computer:, openssl_rb: false)
    order = RubyBuilder::CaOrder.new(File.join(@dir, "run"), script: File.join(@dir, "script.rb"))
    File.write(File.join(@dir, "script.rb"), RubyBuilder::CaOrder::SCRIPT)
    env, arguments = order.launch(kind, bundle: @bundle, computer:)
    arguments = arguments.first(5) + [@computer]
    env = bundled(env) if openssl_rb
    out, status = Open3.capture2e(env, RbConfig.ruby, "-ropenssl", "-e", "#{prelude}\nARGV.replace(#{arguments.drop(1).inspect})\nload #{arguments.first.dump}")
    [out, status.success?]
  end
end
