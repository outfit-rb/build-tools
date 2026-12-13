# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# How a ruby is run to show the order in which its OpenSSL takes CA
# certificates (RubyBuilder::CaOrder), with no ruby: the environment and
# arguments of each run, and the runs a build makes.
class RubyBuilderCaOrderTest < Minitest::Test
  # Records each command, its environment, and its options.
  class Builder
    attr_reader :runs

    def initialize = @runs = []

    def run(env, *command, **options) = @runs << { env:, command:, options: }
  end

  # Each run sets the one variable it is about, unsets the other, and
  # hands the script the ruby's file, whether the ruby looks at the
  # computer's files, its folder, and the computer's files.
  def test_each_run_sets_its_variable_and_unsets_the_other
    order = RubyBuilder::CaOrder.new("/work/ca-order")
    files = RubyBuilder::CaOrder::COMPUTER_FILES

    assert_equal [{ "SSL_CERT_FILE" => nil, "SSL_CERT_DIR" => nil }, ["/work/ca-order/script.rb", "default", "/ruby/cert.pem", "computer", "/work/ca-order", *files]],
      order.launch("default", bundle: "/ruby/cert.pem", computer: true)
    assert_equal({ "SSL_CERT_FILE" => "/work/ca-order/named.pem", "SSL_CERT_DIR" => nil }, order.launch("file", bundle: "/ruby/cert.pem", computer: false).first)
    assert_equal({ "SSL_CERT_FILE" => nil, "SSL_CERT_DIR" => "/work/ca-order/certs" }, order.launch("folder", bundle: "/ruby/cert.pem", computer: false).first)
    assert_equal "bundle", order.launch("folder", bundle: "/ruby/cert.pem", computer: false).last[3]
    assert_equal "/app/ca-order.rb", RubyBuilder::CaOrder.new("/app/ca-order", script: "/app/ca-order.rb").launch("file", bundle: "", computer: true).last.first
  end

  # The script is written into an emptied folder, then run once for each
  # kind, in that folder, with the environment given besides each run's.
  def test_run_writes_the_script_and_runs_it_for_each_kind
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "ca-order")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "named.pem"), "left by an earlier build")
      builder = Builder.new

      RubyBuilder::CaOrder.new(folder).run(builder, "/ruby/bin/ruby", bundle: "/ruby/cert.pem", computer: true, env: { "PATH" => "/ruby/bin" })

      assert_equal ["script.rb"], Dir.children(folder)
      assert_equal RubyBuilder::CaOrder::SCRIPT, File.read(File.join(folder, "script.rb"))
      assert_equal RubyBuilder::CaOrder::KINDS, builder.runs.map { |run| run.fetch(:command)[2] }
      assert(builder.runs.all? { |run| run.fetch(:command).first == "/ruby/bin/ruby" && run.fetch(:options) == { chdir: folder } })
      assert_equal({ "PATH" => "/ruby/bin", "SSL_CERT_FILE" => File.join(folder, "named.pem"), "SSL_CERT_DIR" => nil }, builder.runs[1].fetch(:env))
    end
  end
end
