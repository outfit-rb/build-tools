# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# The steps RubyBuild takes after it has unpacked its sources, which no
# compiler runs in these tests: the order of what it builds, where it puts
# the CA bundle, and what it says when a step fails.
class RubyBuilderRubyBuildTest < Minitest::Test
  PINS = %w[zlib libyaml libffi openssl ruby ca-certificates].to_h do |name|
    [name, { "url" => "https://example.com/#{name}.tar.gz", "sha256" => "0" * 64, "version" => "1.0.0" }]
  end

  # Runs nothing, and answers each download with a file of its name in
  # +folder+, where the CA bundle is a real file. It writes +output+ into
  # the log of the step it fails, which is +failing+.
  class Runner
    attr_reader :ran

    def initialize(folder, failing: nil, output: "")
      @folder = folder
      @failing = failing
      @output = output
      @ran = []
    end

    def fetch(url, _sha256)
      File.join(@folder, File.basename(url)).tap { |file| File.write(file, "-----BEGIN CERTIFICATE-----\n") if url.include?("ca-certificates") }
    end

    def path(file) = file

    def run(*command, out: nil, **)
      env = command.first.is_a?(Hash) ? command.shift : {}
      @ran << [File.basename(out.to_s, ".log"), command, env]
      return unless @failing && out.to_s.end_with?("#{@failing}.log")

      File.write(out, @output)
      raise "#{command.first} failed"
    end
  end

  def build(dir, runner, **)
    RubyBuilder::RubyBuild.new(builder: runner, build_dir: dir, pins: PINS, openssl_target: "linux-x86_64", **)
  end

  def test_the_libraries_are_built_before_ruby_and_ruby_is_installed_with_its_ca_bundle
    Dir.mktmpdir do |dir|
      runner = Runner.new(dir)

      prefix = build(dir, runner).call

      assert_equal File.join(dir, "prefix"), prefix
      steps = runner.ran.map(&:first).reject(&:empty?)
      assert_equal %w[
        zlib-configure
        zlib-make
        zlib-install
        libyaml-configure
        libyaml-make
        libyaml-install
        libffi-configure
        libffi-make
        libffi-install
        openssl-configure
        openssl-make
        openssl-install
        ruby-configure
        ruby-make
        ruby-install
], steps
      assert_equal "-----BEGIN CERTIFICATE-----\n", File.read(File.join(prefix, "libexec", "cert.pem"))
    end
  end

  def test_ruby_is_made_and_installed_with_the_options_it_is_given
    Dir.mktmpdir do |dir|
      runner = Runner.new(dir)

      build(dir, runner, make_options: %w[EXE_LDFLAGS=-pie]).call

      made, installed = %w[ruby-make ruby-install].map { |step| runner.ran.find { |name, _, _| name == step }[1] }
      assert_includes made, "EXE_LDFLAGS=-pie"
      assert_includes installed, "EXE_LDFLAGS=-pie"
      assert_equal %w[make install-nodoc], [made.first, installed[1]]
    end
  end

  def test_a_ruby_that_keeps_its_ca_bundle_elsewhere_has_it_there
    Dir.mktmpdir do |dir|
      runner = Runner.new(dir)

      prefix = build(dir, runner, bundle: -> (root) { File.join(root, "lib", "ruby", "cert.pem") }).call

      assert_path_exists File.join(prefix, "lib", "ruby", "cert.pem")
      refute_path_exists File.join(prefix, "libexec", "cert.pem")
    end
  end

  def test_a_step_that_fails_shows_the_end_of_its_log_and_raises
    Dir.mktmpdir do |dir|
      runner = Runner.new(dir, failing: "ruby-make", output: (1..200).map { |number| "line #{number}\n" }.join)

      error = nil
      _, err = capture_io { error = assert_raises(RuntimeError) { build(dir, runner).call } }

      assert_equal "make failed", error.message
      assert_equal (51..200).map { |number| "line #{number}\n" }.join, err
      assert_equal "ruby-make", runner.ran.last.first
    end
  end
end
