# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ca_bundles"
require_relative "support/patched_source"
require_relative "../tasks/ruby_builder"

# The steps every phone's ruby takes whichever toolchain it builds with
# (RubyBuilder::Mobile): which each of Ruby's builds runs and in what
# order, the build machine's miniruby and the builtin binary it writes, and
# what stops a build. A stand-in for the computer's tools leaves what each
# would, so no compiler or Xcode runs.
class RubyBuilderMobileTest < Minitest::Test
  # A phone's ruby whose toolchain is named by what the test gives it.
  class Phone < RubyBuilder::Mobile
    attr_reader :packaged

    private def host_triple(target) = "#{target.name}-host"
    private def environment(target) = { "CC" => "cc-#{target.name}" }
    private def target_options(_target, _deps) = ["--target-option"]
    private def openssl_options(_target) = ["--openssl-option"]
    private def openssl_environment(_target) = { "OPENSSL" => "env" }

    private def package(stage)
      @packaged = stage
    end

    # Ruby's source with no patch applied, which each build would apply
    # for a second a time to files the tests write; a test of the patches
    # asks for them.
    private def prepare_source(source)
      @patching ? super : unpack_into(@builder.sources.fetch("ruby"), source)
    end

    def patching!
      @patching = true
      self
    end
  end

  def test_every_phone_leaves_out_the_extensions_of_windows_and_ruby_s_tests
    assert_equal %w[win32 win32ole -test-/*], Phone.allocate.__send__(:without_extensions)
  end

  # Leaves what each command of a phone's build leaves, from the sources
  # it unpacks, which hold what the series of patches change, to the
  # static libruby make writes. Each command it runs is kept, with its
  # environment and folder. +jits+ is what the Makefile of the build
  # machine's miniruby says of the JITs, +binary+ the text the builtin
  # binary has, and +makefile+ the Makefile configure leaves in the
  # target's build folder.
  class Machine
    attr_reader :ran, :platform, :sources

    MAKEFILE = "YJIT_SUPPORT=no\nZJIT_SUPPORT=no\nBUILTIN_BINARY = no\n"

    def initialize(dir, jits: "YJIT_SUPPORT=no\nZJIT_SUPPORT=no\n", binary: "BUILTIN_BINARY_SIZE", makefile: MAKEFILE, failing: nil, opt_in: false)
      @dir = dir
      @opt_in = opt_in
      @jits = jits
      @binary = binary
      @makefile = makefile
      @failing = failing
      @platform = RubyBuilder.platform("android")
      @sources = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))
      @ran = []
    end

    def opt_in? = @opt_in
    def path(file) = file

    def fetch_pin(pin) = fetch(pin.fetch("url"), pin.fetch("sha256"))

    def fetch(url, _sha256)
      ca = url == @sources.dig("mobile", "ca-certificates", "url")
      path = File.join(@dir, "downloads", ca ? "cacert.pem" : File.basename(url))
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, ca ? CaBundles.pinned : "")
      path
    end

    def run(*command, chdir: nil, out: nil, **)
      env = command.first.is_a?(Hash) ? command.shift : {}
      @ran << [command, env, chdir]
      File.write(out, "the end of the log\n") if out && @failing && out.end_with?("#{@failing}.log")
      raise "#{command.first} failed" if @failing && out&.end_with?("#{@failing}.log")

      leave(command, chdir)
    end

    private def leave(command, chdir)
      case command
      in ["tar", "-xzf", tarball, "-C", folder, *] then unpack(File.basename(tarball), folder)
      in ["./configure", *] then configured(chdir)
      in [%r{/configure\z}, *] then File.write(File.join(chdir, "Makefile"), @jits)
      in [%r{/miniruby\z}, *, "-o", binary, _] then File.write(binary, @binary)
      in ["make", "install-nodoc", destdir, *] then install(destdir.delete_prefix("DESTDIR="))
      in ["make", *] then make(chdir)
      else nil
      end
    end

    private def unpack(name, folder)
      if name.start_with?("ruby")
        PatchedSource.write(folder, File.join(RubyBuilder::Patches::FOLDER, "4.1"), "android")
        { "gems/bundled_gems" => "minitest 5.0\n", "tool/generic_erb.rb" => "", "template/builtin_binary.rbbin.tmpl" => "", "lib/set.rb" => "" }.each do |path, text|
          FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
          File.write(File.join(folder, path), text)
        end
      elsif name.start_with?("openssl")
        PatchedSource.write(folder, File.join(RubyBuilder::Patches::OPENSSL, "3.5"), "android")
      end
    end

    private def configured(build)
      File.write(File.join(build, "Makefile"), @makefile)
      File.write(File.join(build, "rbconfig.rb"), %(  CONFIG["ruby_version"] = "4.0.0+8"\n  CONFIG["ENABLE_SHARED"] = "yes"\n))
    end

    private def install(root)
      FileUtils.mkdir_p(File.join(root, "lib", "ruby", "4.0.0"))
      File.write(File.join(root, "lib", "ruby", "4.0.0", "set.rb"), "")
    end

    private def make(build)
      FileUtils.touch([File.join(build, "libruby-static.a"), File.join(build, "libruby.a")])
    end
  end

  def setup
    @dir = Dir.mktmpdir("mobile")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def phone(**)
    machine = Machine.new(@dir, **)
    [Phone.new(builder: machine, build_dir: File.join(@dir, "build")), machine]
  end

  def targets
    RubyBuilder.platform("android").targets
  end

  def test_a_phones_build_makes_the_host_miniruby_first_with_the_build_machines_own_compiler
    recipe, machine = phone

    recipe.build(File.join(@dir, "stage"))

    host, make = machine.ran.select { |_, _, chdir| chdir == File.join(@dir, "build", "host") }
    assert_equal [File.join(@dir, "build", "rubies", "source", "configure"), "--disable-shared", "--disable-yjit", "--disable-zjit", "--disable-install-doc"],
      host.first.first(5)
    assert_equal ["make", "-j#{Etc.nprocessors}", "miniruby", "dump_ast"], make.first
    assert_equal [File.join(@dir, "build", "host")] * 2, [host.last, make.last]
    assert_equal(%w[CC CXX CFLAGS CPPFLAGS LDFLAGS AR RANLIB IPHONEOS_DEPLOYMENT_TARGET XROS_DEPLOYMENT_TARGET].to_h { |name| [name, nil] }, host[1])
  end

  # Each phone's series of patches changes Ruby's source as the patches
  # say: the first of Android's adds a line to psych's extconf.rb.
  def test_ruby_is_unpacked_and_patched_with_the_phones_series_of_patches
    recipe, = phone
    source = File.join(@dir, "source")
    patch = Series.load(File.join(RubyBuilder::Patches::FOLDER, "4.1"), "android").patches.first
    added = File.readlines(patch).drop_while { |line| !line.start_with?("+++ ") }.grep(/\A\+/).drop(1).first.delete_prefix("+")

    recipe.patching!.__send__(:prepare_source, source)

    assert_includes File.read(File.join(source, "ext", "psych", "extconf.rb")), added
    assert_path_exists File.join(source, "gems", "bundled_gems")
  end

  def test_a_phones_build_builds_each_target_in_its_own_folder_from_the_libraries_built_for_it
    recipe, machine = phone

    recipe.build(File.join(@dir, "stage"))

    targets.each do |target|
      configure = machine.ran.find { |command, _, chdir| command.first == "./configure" && chdir == File.join(@dir, "build", "rubies", target.name, "ruby") }
      libraries = %w[libyaml openssl libffi].to_h { |name| [name.to_sym, File.join(@dir, "build", target.name, name)] }
      assert_includes configure.first, "--host=#{target.name}-host"
      assert_includes configure.first, "--with-openssl-dir=#{libraries.fetch(:openssl)}"
      assert_includes configure.first, "--with-libyaml-dir=#{libraries.fetch(:libyaml)}"
      assert_includes configure.first, "--target-option"
      assert_equal({ "CC" => "cc-#{target.name}" }, configure[1])
      installs = machine.ran.select { |command, _, _| command.first(2) == ["make", "install-nodoc"] }
      assert_includes installs.map { |command, _, _| command[2] }, "DESTDIR=#{File.join(@dir, 'build', 'rubies', target.name, 'root')}"
    end
  end

  # The opt-in ruby's Ruby is configured with the GMP built for each
  # target, and the default ruby's without GMP.
  def test_only_a_phones_opt_in_ruby_links_gmp_built_for_each_target
    recipe, machine = phone(opt_in: true)
    recipe.build(File.join(@dir, "stage"))
    default, plain = phone
    default.build(File.join(@dir, "stage"))

    options = [machine, plain].map do |each|
      each.ran.filter_map { |command, _, chdir| command if command.first == "./configure" && chdir.end_with?("/ruby") }
    end
    assert_equal [2, 2], options.map(&:size)
    options.first.each { |command| refute_includes command, "--without-gmp" }
    options.last.each { |command| assert_includes command, "--without-gmp" }
    targets.each do |target|
      folder = File.join(@dir, "build", "rubies", target.name, "gmp")
      configure = machine.ran.find { |command, _, chdir| command.first == "./configure" && chdir == folder }
      assert_includes configure.first, "--host=#{target.triple}"
      assert_includes configure.first, "--prefix=#{folder}-prefix"
    end
    refute(plain.ran.any? { |_, _, chdir| chdir&.end_with?("/gmp") })
  end

  def test_the_compiler_and_the_linker_look_in_libffis_and_gmps_folders
    recipe, = phone

    assert_equal "-I/ffi/include -I/gmp/include", recipe.__send__(:search_options, { openssl: "/ssl", libffi: "/ffi", gmp: "/gmp" }, "-I", "include")
    assert_equal "-L/ffi/lib", recipe.__send__(:search_options, { libffi: "/ffi" }, "-L", "lib")
  end

  def test_a_phones_build_writes_the_builtin_binary_the_target_would_and_has_make_keep_it
    recipe, machine = phone

    recipe.build(File.join(@dir, "stage"))

    build = File.join(@dir, "build", "rubies", targets.first.name, "ruby")
    assert_includes File.read(File.join(build, "Makefile")), "BUILTIN_BINARY = yes\n"
    assert_equal "\nbuiltin_binary.rbbin: ; @:\n", File.read(File.join(build, "GNUmakefile"))
    miniruby = machine.ran.find { |command, _, _| command.first == File.join(@dir, "build", "host", "miniruby") }
    assert_equal File.join(build, "builtin_binary.rbbin"), miniruby.first[miniruby.first.index("-o") + 1]
  end

  def test_a_phones_build_prunes_each_installed_ruby_and_packs_the_roots
    recipe, = phone

    recipe.build(File.join(@dir, "stage"))

    roots = recipe.instance_variable_get(:@roots)
    assert_equal targets, roots.keys
    assert_equal File.join(@dir, "build", "rubies", targets.first.name, "root"), roots.fetch(targets.first)
    assert_equal ["4.0.0"], Dir.children(File.join(roots.fetch(targets.first), "lib", "ruby"))
  end

  def test_a_build_stops_where_the_builtins_of_the_host_miniruby_are_not_the_targets
    recipe, = phone(jits: "YJIT_SUPPORT=yes\nZJIT_SUPPORT=no\n")

    error = assert_raises(RuntimeError) { recipe.build(File.join(@dir, "stage")) }

    assert_equal "the build machine's miniruby has the JITs {\"YJIT_SUPPORT\" => \"yes\", \"ZJIT_SUPPORT\" => \"no\"}, the target's Ruby " \
      "{\"YJIT_SUPPORT\" => \"no\", \"ZJIT_SUPPORT\" => \"no\"}, so its builtins differ", error.message
  end

  def test_a_build_stops_where_the_builtin_binary_holds_no_builtin
    recipe, = phone(binary: "")

    error = assert_raises(RuntimeError) { recipe.build(File.join(@dir, "stage")) }

    assert_match(/builtin_binary\.rbbin holds no builtin binary\z/, error.message)
  end

  def test_a_build_stops_where_the_makefile_does_not_say_it_has_no_builtin_binary
    recipe, = phone(makefile: "YJIT_SUPPORT=no\nZJIT_SUPPORT=no\n")

    error = assert_raises(RuntimeError) { recipe.build(File.join(@dir, "stage")) }

    assert_match(%r{/Makefile has no BUILTIN_BINARY = no\z}, error.message)
  end

  def test_a_target_whose_build_left_no_static_libruby_is_refused
    recipe, = phone
    build = File.join(@dir, "ruby")
    FileUtils.mkdir_p(build)
    File.write(File.join(build, "libruby.a"), "")

    error = assert_raises(RuntimeError) { recipe.__send__(:archives, build) }

    assert_equal "#{build} built no static libruby", error.message
  end

  def test_the_static_librubys_are_the_ones_ruby_names_and_neither_the_jits_nor_the_bundle
    recipe, = phone
    build = File.join(@dir, "ruby")
    %w[libruby-static.a libruby.4.1-static.a libruby.a target/release/libyjit.a .bundle/gems/x.a].each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(build, path)))
      File.write(File.join(build, path), "")
    end

    assert_equal [File.join(build, "libruby-static.a"), File.join(build, "libruby.4.1-static.a")].sort, recipe.__send__(:archives, build).sort
  end

  def test_libraries_built_before_for_a_target_are_not_built_again
    recipe, machine = phone
    target = targets.first
    FileUtils.mkdir_p(File.join(@dir, "build", target.name, "libyaml", "lib"))
    File.write(File.join(@dir, "build", target.name, "libyaml", "lib", "libyaml.a"), "")
    FileUtils.mkdir_p(File.join(@dir, "build", target.name, "openssl", "lib"))
    File.write(File.join(@dir, "build", target.name, "openssl", "lib", "libssl.a"), "")

    recipe.__send__(:build_dependencies, target)

    assert_empty machine.ran.select { |command, _, _| command.first == "./configure" && command.include?("--prefix=#{File.join(@dir, 'build', target.name, 'libyaml')}") }
    assert_empty machine.ran.select { |command, _, _| command.first == "./Configure" }
    assert(machine.ran.any? { |command, _, _| command.first == "./configure" && command.include?("--disable-multi-os-directory") })
  end

  def test_openssl_is_built_for_each_target_from_its_patched_source_with_the_targets_options
    recipe, machine = phone
    target = targets.last

    prefix = recipe.__send__(:build_openssl, target)

    configure = machine.ran.find { |command, _, _| command.first == "./Configure" }
    assert_equal ["./Configure", target.openssl, "no-shared", "no-tests", "no-apps", "no-docs", "no-module", "--openssl-option", "--prefix=#{prefix}", "--libdir=lib"], configure.first
    assert_equal({ "OPENSSL" => "env" }, configure[1])
    assert_equal %w[./Configure make make], machine.ran.map { |command, _, _| command.first }.last(3)
  end

  def test_the_pinned_ca_bundle_is_written_as_cert_pem
    recipe, = phone
    libexec = File.join(@dir, "libexec")

    recipe.__send__(:copy_certificates, libexec)

    assert_equal CaBundles.pinned, File.binread(File.join(libexec, "cert.pem"))
  end

  def test_a_step_that_fails_shows_the_end_of_its_log_and_raises
    recipe, = phone(failing: "host-make")

    error = nil
    _, err = capture_io { error = assert_raises(RuntimeError) { recipe.build(File.join(@dir, "stage")) } }

    assert_equal "make failed", error.message
    assert_equal "the end of the log\n", err
  end
end
