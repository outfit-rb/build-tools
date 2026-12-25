# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"
require_relative "support/without_crypt"
require_relative "../tasks/ruby_builder"

# How a default glibc Linux ruby's build compiles musl's hash functions for
# String#crypt (RubyBuilder::Crypt), and what each glibc ruby's build
# holds the method to, with no compiler.
class RubyBuilderCryptTest < Minitest::Test
  include WithoutCrypt

  Crypt = RubyBuilder::Crypt
  CASES = Crypt::CASES

  # Stands in for the builder: keeps the commands it would run, unpacks a
  # +source+ of musl, as its files' text by their paths, for tar, and
  # answers a program with +printed+.
  class Commands
    attr_reader :ran, :fetched

    def initialize(source = {}, printed: "", platform: "x86_64-linux", opt_in: false)
      @source = source
      @printed = printed
      @platform = platform
      @opt_in = opt_in
      @ran = []
    end

    def platform = Outfit::Platform.find(@platform)
    def opt_in? = @opt_in
    def cc = "cc"
    def sources = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))

    def fetch_pin(pin)
      @fetched = pin
      File.basename(pin.fetch("url"))
    end

    def run(*command, **)
      @ran << command
      return unless command.first == "tar"

      @source.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(command[4], path)))
        File.binwrite(File.join(command[4], path), text)
      end
    end

    def capture(*command)
      @ran << command
      @printed
    end
  end

  LIMITS = "#define KEY_MAX 256\n#define SALT_MAX 16\n#define ROUNDS_MAX 9999999\n"
  MUSL = {
    "include/crypt.h" => "struct crypt_data;\n",
    "src/crypt/crypt_des.c" => " * Copyright (c) 1994 David Burren\n",
    "src/crypt/crypt_md5.c" => "/* md5 */\nint x;\n/*-\n * Copyright (c) 2003 Poul-Henning Kamp\n",
    "src/crypt/crypt_blowfish.c" => " * Copyright (c) 1998-2014 Solar Designer and it is hereby released to the\n",
    "src/crypt/crypt_sha256.c" => LIMITS,
    "src/crypt/crypt_sha512.c" => LIMITS,
  }.freeze

  def build(commands = Commands.new(MUSL))
    Dir.mktmpdir do |dir|
      crypt = Crypt.new(builder: commands, build_dir: dir)
      crypt.build
      yield crypt, dir, commands
    end
  end

  # The library holds the crypt_r of crypt.c, in place of musl's, and each
  # hash function that it calls.
  def test_the_library_holds_outfits_crypt_r_and_musls_hash_functions
    build do |crypt, dir, commands|
      compiled = commands.ran.select { |command| command.first == "cc" }
      objects = compiled.map(&:last)

      assert_equal %w[crypt.c crypt_des.c crypt_md5.c crypt_blowfish.c crypt_sha256.c crypt_sha512.c], compiled.map { |command| File.basename(command[-3]) }
      assert_equal ["ar", "rcs", File.join(crypt.prefix, "lib", "libmuslcrypt.a"), *objects], commands.ran.last
      assert_equal "struct crypt_data;\n", File.read(File.join(crypt.prefix, "include", "crypt.h"))
      assert(objects.all? { |object| object.start_with?(dir) })
    end
  end

  # A program or a gem in Ruby's process may link a libcrypt of its own, and
  # a crypt_r that libruby exported would take that one's place.
  def test_libruby_exports_no_function_of_the_library
    build do |_crypt, _dir, commands|
      commands.ran.select { |command| command.first == "cc" }.each { |command| assert_includes command, "-fvisibility=hidden" }
    end
  end

  # libxcrypt hashes keys of up to 511 bytes and takes up to 999,999,999
  # rounds, and musl's SHA-2 functions refuse what is past 256 and
  # 9,999,999.
  def test_musls_sha_2_functions_take_the_keys_and_rounds_that_libxcrypts_take
    build do |_crypt, dir, _commands|
      %w[crypt_sha256.c crypt_sha512.c].each do |name|
        assert_equal "#define KEY_MAX 511\n#define SALT_MAX 16\n#define ROUNDS_MAX 999999999\n", File.read(File.join(dir, "musl", "src", "crypt", name))
      end
    end
  end

  # A move of the pin to a release that defines a limit another way fails
  # the build, which would otherwise go on with musl's limit.
  def test_a_release_of_musl_with_another_limit_fails_the_build
    moved = MUSL.merge("src/crypt/crypt_sha512.c" => LIMITS.sub("256", "300"))

    error = assert_raises(RuntimeError) { build(Commands.new(moved)) { flunk "built" } }

    assert_match(%r{/crypt_sha512\.c has no line "#define KEY_MAX 256"\z}, error.message)
  end

  # A notice can be anywhere in a file, and a move of the pin can bring one
  # that no ruby's notices have yet.
  def test_a_copyright_line_that_the_notices_lack_fails_the_build
    moved = MUSL.merge("src/crypt/crypt_sha256.c" => "#{LIMITS} * Copyright (c) 2027 Somebody Else\n")

    error = assert_raises(RuntimeError) { build(Commands.new(moved)) { flunk "built" } }

    assert_equal "inputs/notices/musl-crypt/ lacks the notice of crypt_sha256.c: Copyright (c) 2027 Somebody Else", error.message
  end

  # musl's server is out of reach for minutes at a time.
  def test_the_download_takes_the_pins_mirrors
    build { |_crypt, _dir, commands| refute_empty commands.fetched.fetch("mirrors") }
  end

  # The opt-in rubies hold libxcrypt, and every other platform's C library
  # decides what its String#crypt does.
  def test_only_a_default_glibc_linux_ruby_holds_the_functions
    held = [*Outfit::Platform.names, "ios", "android"].product([false, true]).select { |platform, opt_in| Crypt.held?(platform, opt_in:) }

    assert_equal [["aarch64-linux", false], ["x86_64-linux", false]], held.sort_by(&:first)
  end

  # A caller whose license map lists no entry for them builds its rubies
  # without them.
  def test_a_map_that_lists_no_entry_for_the_functions_holds_none
    map = YAML.safe_load_file(LicenseAudit::MAP)
    map.fetch("components").reject! { |entry| entry.fetch("id") == "musl-crypt" }

    refute Crypt.held?("x86_64-linux", opt_in: false, map:)
  end

  def printed(results = CASES.map(&:result)) = results.map { |result| "#{result}\n" }.join

  # The build's output has the hash of each kind of salt.
  def test_a_build_shows_the_hash_of_each_kind_of_salt
    commands = Commands.new(printed:)

    out, = capture_io { Crypt.check(commands, "bin/ruby") }

    assert_equal CASES.size, out.lines.size
    assert_includes out, "x86_64-linux: String#crypt, traditional DES: ab gives abJnggxhB/yWI\n"
    assert_equal ["bin/ruby", "-W0", "-e", Crypt::SCRIPT, "password", "ab"], commands.ran.first.first(6)
  end

  # The formats that the rubies share, and an error for what neither hashes.
  def test_the_salts_a_build_shows_are_of_every_format_the_rubies_share
    prefixes = CASES.reject { |each| each.result.start_with?("Errno") }.map { |each| each.setting[/\A(?:\$\w+\$|_)?/] }

    assert_equal ["", "_", "$1$", "$2a$", "$2b$", "$2x$", "$2y$", "$5$", "$6$"], prefixes.uniq
    assert_equal %w[Errno::ERANGE Errno::EINVAL], CASES.map(&:result).grep(/\AErrno/).uniq
  end

  def test_a_ruby_that_gives_another_hash_fails_its_build
    results = CASES.map(&:result)
    results[0] = "NotImplementedError"

    error = assert_raises(RuntimeError) { capture_io { Crypt.check(Commands.new(printed: printed(results)), "bin/ruby") } }

    assert_equal "bin/ruby has another String#crypt than every glibc ruby: traditional DES gives NotImplementedError, not abJnggxhB/yWI", error.message
  end

  # Ruby 4.2 removes the method, and a build of Ruby's master meets that
  # before a person drops the entry from its map.
  def test_a_ruby_without_the_method_passes_and_the_build_says_so
    out, = capture_io { Crypt.check(Commands.new, "bin/ruby") }

    assert_equal "x86_64-linux: this Ruby has no String#crypt\n", out
  end

  # What Crypt::SCRIPT prints for +arguments+ in this computer's Ruby, once
  # the class String has run +body+, since that Ruby may have the method or
  # lack it.
  def script(body, *)
    out, status = Open3.capture2(RbConfig.ruby, "-W0", "-e", "class String; #{body}; end", "-e", Crypt::SCRIPT, *)
    assert_predicate status, :success?
    out.lines(chomp: true)
  end

  def test_the_script_prints_the_hash_or_the_class_of_the_error
    body = 'def crypt(setting) = (setting == "ab") ? "abHASH" : raise(setting == "!!" ? Errno::EINVAL : NotImplementedError)'

    assert_equal %w[abHASH Errno::EINVAL NotImplementedError], script(body, "password", "ab", "password", "!!", "password", "cd")
  end

  def test_the_script_prints_nothing_without_the_method
    assert_empty script("remove_method :crypt", "password", "ab")
  end

  # The build of each glibc ruby ends with the check, but for a default
  # ruby whose map lists no code for the method, whose build is as before.
  def test_each_glibc_ruby_that_has_the_method_is_checked
    checked = lambda do |opt_in|
      recipe = RubyBuilder::Linux.new(builder: Commands.new(printed:, opt_in:), build_dir: "work")
      %i[copy_ruby finish check_embedder check_ca_order check_gmp check_extension].each { |step| recipe.define_singleton_method(step) { |_stage| nil } }
      recipe.define_singleton_method(:unpack_ruby) { "prefix" }
      capture_io { recipe.build("stage") }.first
    end

    assert_includes checked.call(false), "String#crypt, SHA-512"
    assert_includes checked.call(true), "String#crypt, SHA-512"
    without_crypt do
      assert_empty checked.call(false)
      assert_includes checked.call(true), "String#crypt, SHA-512"
    end
  end
end
