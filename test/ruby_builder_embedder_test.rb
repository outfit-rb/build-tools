# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# The program in miniature that embeds a finished ruby and names its CA
# certificate file with ruby_embed_ssl_cert_file (RubyBuilder::Embedder),
# and how each recipe builds it, with no compiler.
class RubyBuilderEmbedderTest < Minitest::Test
  # Records each command and the options it was run with, and names
  # the C compiler +cc+.
  class Builder
    attr_reader :runs, :platform

    def initialize(platform: "x86_64-linux", cc: "cc")
      @platform = Outfit::Platform.find(platform)
      @cc = cc
      @runs = []
    end

    def cc = @cc

    def run(*command, **options)
      env = command.first.is_a?(Hash) ? command.shift : {}
      @runs << { env:, command:, options: }
    end
  end

  # The program names the CA file its first argument names before Ruby
  # starts, and hands Ruby the rest; its script is written beside it.
  def test_write_writes_the_program_and_its_script_into_an_empty_folder
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "embedder")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "named.pem"), "left by an earlier build")

      source = RubyBuilder::Embedder.new(folder).write

      assert_equal File.join(folder, "embedder.c"), source
      program = File.read(source)
      assert_operator program.index("ruby_embed_ssl_cert_file = argv[1];"), :<, program.index("ruby_init();")
      assert_includes program, "RUBY_EXTERN const char *ruby_embed_ssl_cert_file;"
      assert_equal RubyBuilder::Embedder::SCRIPT, File.read(File.join(folder, "script.rb"))
      assert_equal %w[embedder.c script.rb], Dir.children(folder).sort
    end
  end

  # The program is given one file and SSL_CERT_FILE holds another, so that the
  # script can tell which one OpenSSL trusts.
  def test_run_names_one_file_to_the_program_and_another_in_ssl_cert_file
    builder = Builder.new
    embedder = RubyBuilder::Embedder.new("/work/embedder", program: "embedder.exe")

    embedder.run(builder, { "PATH" => "/ruby/bin" })

    run = builder.runs.last
    assert_equal ["/work/embedder/embedder.exe", "/work/embedder/named.pem", "/work/embedder/script.rb"], run.fetch(:command)
    assert_equal({ "SSL_CERT_FILE" => "/work/embedder/environment.pem", "PATH" => "/ruby/bin" }, run.fetch(:env))
    assert_equal({ chdir: "/work/embedder" }, run.fetch(:options))
    assert_equal "/work/embedder/embedder.exe", embedder.program
  end

  # Ruby's headers are two folders on the include path: include/ruby-ABI,
  # and the one in it for the platform, which holds ruby/config.h.
  def test_the_include_path_holds_rubys_headers_and_its_platforms
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "lib/ruby/4.1.0+5"))
      headers = File.join(root, "include", "ruby-4.1.0+5")
      FileUtils.mkdir_p(File.join(headers, "ruby"))
      error = assert_raises(RuntimeError) { RubyBuilder::Embedder.include_options(root) }
      assert_equal "#{headers} holds no one platform's ruby/config.h: ", error.message

      FileUtils.mkdir_p(File.join(headers, "x86_64-linux", "ruby"))
      File.write(File.join(headers, "x86_64-linux", "ruby", "config.h"), "")

      assert_equal ["-I#{headers}", "-I#{File.join(headers, 'x86_64-linux')}"], RubyBuilder::Embedder.include_options(root)
    end
  end

  # A ruby with Ruby's headers for x86_64-linux in +root+.
  def make_ruby(root)
    FileUtils.mkdir_p(File.join(root, "lib/ruby/4.1.0+5"))
    FileUtils.mkdir_p(File.join(root, "include/ruby-4.1.0+5/x86_64-linux/ruby"))
    File.write(File.join(root, "include/ruby-4.1.0+5/x86_64-linux/ruby/config.h"), "")
  end

  # A macOS or Linux ruby's build compiles the program with the build's
  # C compiler against the ruby's headers and its shared libruby, which
  # the program finds in the ruby's lib, and runs it.
  def test_a_unix_ruby_build_compiles_and_runs_a_program_that_embeds_it
    Dir.mktmpdir do |dir|
      stage = File.join(dir, "stage")
      make_ruby(stage)
      builder = Builder.new(cc: "gcc")
      recipe = RubyBuilder::Linux.new(builder:, build_dir: dir)
      folder = File.join(dir, "embedder")
      lib = File.join(stage, "lib")

      recipe.check_embedder(stage)

      compile, run = builder.runs
      compiled = [
        "gcc",
        *RubyBuilder::Embedder.include_options(stage),
        File.join(folder, "embedder.c"),
        "-L#{lib}",
        "-lruby",
        "-Wl,-rpath,#{lib}",
        "-o",
        File.join(folder, "embedder"),
      ]
      assert_equal compiled, compile.fetch(:command)
      assert_equal [File.join(folder, "embedder"), File.join(folder, "named.pem"), File.join(folder, "script.rb")], run.fetch(:command)
    end
  end

  # The check comes last in a Unix recipe's build, once the ruby's files
  # are where they ship from.
  def test_a_unix_ruby_is_checked_after_it_is_finished
    steps = []
    recipe = RubyBuilder::Musl.new(builder: Builder.new(platform: "x86_64-linux-musl"), build_dir: "/work")
    recipe.define_singleton_method(:unpack_ruby) { steps << :unpack }
    recipe.define_singleton_method(:copy_ruby) { |_stage| steps << :copy }
    recipe.define_singleton_method(:finish) { |_stage| steps << :finish }
    recipe.define_singleton_method(:check_embedder) { |stage| steps << [:check, stage] }

    recipe.build("/work/stage")

    assert_equal [:unpack, :copy, :finish, [:check, "/work/stage"]], steps
  end
end
