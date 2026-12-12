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

  # Records each command, and answers llvm-nm and llvm-readelf as the NDK's
  # tools would for an openssl extension that imports +imported+ and
  # needs +needed+.
  class NdkBuilder < Builder
    def initialize(imported: "ruby_embed_ssl_cert_file", needed: "libruby.so")
      super(platform: "x86_64-linux")
      @imported = imported
      @needed = needed
    end

    def capture(*command)
      case File.basename(command.first)
      when "llvm-nm" then "                 U #{@imported}\n                 U rb_define_module\n"
      when "llvm-readelf" then "  0x0000000000000001 (NEEDED)       Shared library: [#{@needed}]\n"
      end
    end
  end

  # An Android recipe whose NDK's tools are in /ndk/bin.
  def android(builder, dir)
    RubyBuilder::Android.new(builder:, build_dir: dir).tap { |recipe| recipe.define_singleton_method(:tools) { "/ndk/bin" } }
  end

  # An Android app's native code links libruby.so with the NDK's
  # compiler; no build can run it, so the build links the program for
  # each ABI, and reads that Ruby's openssl extension takes the variable
  # from libruby.so, which it needs.
  def test_an_android_ruby_build_links_a_program_that_embeds_it_and_reads_the_extensions_import
    Dir.mktmpdir do |dir|
      root = File.join(dir, "root")
      make_ruby(root)
      builder = NdkBuilder.new
      target = RubyBuilder::Mobile::PLATFORMS.fetch("android").targets.first
      folder = File.join(dir, target.name, "embedder")
      openssl = "/package/liboutfittedrubyext.4.1.0+5.aarch64-linux-android.openssl.so"

      android(builder, dir).check_embedder(target, root, "/package/libruby.so", ["/package/liboutfittedrubyext.4.1.0+5.json.so", openssl])

      linked = [
        "/ndk/bin/aarch64-linux-android26-clang",
        "-fPIE",
        "-pie",
        *RubyBuilder::Embedder.include_options(root),
        File.join(folder, "embedder.c"),
        "-L/package",
        "-lruby",
        "-o",
        File.join(folder, "embedder"),
      ]
      assert_equal [linked], builder.runs.map { |run| run.fetch(:command) }
    end
  end

  # An openssl extension that defines the variable itself, or reads none,
  # or doesn't need libruby.so, would ignore what an app's native code
  # sets in libruby.so.
  def test_an_android_ruby_fails_when_its_openssl_extension_takes_no_variable_from_libruby
    Dir.mktmpdir do |dir|
      root = File.join(dir, "root")
      make_ruby(root)
      target = RubyBuilder::Mobile::PLATFORMS.fetch("android").targets.first
      openssl = "/package/liboutfittedrubyext.openssl.so"
      check = -> (builder) { android(builder, dir).check_embedder(target, root, "/package/libruby.so", [openssl]) }

      error = assert_raises(RuntimeError) { check.call(NdkBuilder.new(imported: "rb_define_module")) }
      assert_equal "#{openssl} does not take ruby_embed_ssl_cert_file from libruby.so, where an app sets it", error.message
      assert_raises(RuntimeError) { check.call(NdkBuilder.new(needed: "libc.so")) }
      error = assert_raises(RuntimeError) { android(NdkBuilder.new, dir).check_embedder(target, root, "/package/libruby.so", []) }
      assert_equal "the Android ruby for #{target.name} has no openssl extension", error.message
    end
  end

  # Each ABI's program is linked once its extensions are copied out of
  # its tree, which then holds only what both ABIs share.
  def test_an_android_ruby_checks_each_abi_after_its_extensions_are_copied
    Dir.mktmpdir do |dir|
      steps = []
      recipe = android(Builder.new, dir)
      targets = RubyBuilder::Mobile::PLATFORMS.fetch("android").targets
      recipe.instance_variable_set(:@roots, targets.to_h { |target| [target, "/#{target.name}"] })
      recipe.define_singleton_method(:link) { |target, _root| ["/#{target.name}/libruby.so"] }
      recipe.define_singleton_method(:extension_files) do |target, _root|
        steps << [:copied, target.name]
        [["/#{target.name}/openssl.so"], []]
      end
      recipe.define_singleton_method(:check_embedder) { |target, *rest| steps << [:checked, target.name, *rest] }
      %i[merge_trees copy_certificates].each { |name| recipe.define_singleton_method(name) { |_stage| nil } }
      recipe.define_singleton_method(:pack_aar) { |_libraries, _aar| nil }

      recipe.__send__(:package, dir)

      expected = targets.flat_map do |target|
        [[:copied, target.name], [:checked, target.name, "/#{target.name}", "/#{target.name}/libruby.so", ["/#{target.name}/openssl.so"]]]
      end
      assert_equal expected, steps
    end
  end
end
