# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/crypt_map"
require_relative "../tasks/ruby_builder"
require_relative "../tasks/ruby_archive"

# The Rubies rubies' builds keep by the digest of their inputs, and
# unpack again instead of compiling Ruby: which inputs the key reads, and
# what a kept Ruby gives back, with no compiler.
class RubyBuilderBuiltRubyTest < Minitest::Test
  include CryptMap

  SOURCES = {
    "ruby" => { "version" => "4.0.0", "sha256" => "a" * 64 },
    "musl-ruby" => { "openssl" => { "version" => "1.1.1" } },
    "libxcrypt" => { "version" => "1.2.3" },
    "gmp" => { "version" => "1.0.0" },
    "musl" => { "version" => "1.0.0" },
    "llvm-mingw" => { "version" => "20261101" },
  }.freeze

  def setup
    @work = Dir.mktmpdir
    @store = File.join(@work, "rubies")
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def builder(sources = SOURCES, name: "x86_64-linux", opt_in: false)
    path = File.join(@work, "sources-#{sources.hash}.yml")
    File.write(path, YAML.dump(sources))
    platform = Outfit::Platform.find(name)
    RubyBuilder.new(platform:, host: platform, work: File.join(@work, "runtime"), sources: path, opt_in:).tap do |builder|
      # The computer's compilers are inputs too (Key.toolchain), and asking
      # them would make each key a process or two slower.
      builder.define_singleton_method(:toolchain) { { "cc --version" => "cc 14" } }
    end
  end

  def moved(path, value)
    sources = Marshal.load(Marshal.dump(SOURCES))
    *keys, last = path
    keys.reduce(sources) { |hash, key| hash.fetch(key) }[last] = value
    sources
  end

  # A RubyArchive whose build folder holds what its #ruby leaves, with a
  # pkg-config file that names that folder, as a build's do.
  def built(builder, folder)
    archive = RubyArchive.new(platform: builder.platform, work: File.join(@work, folder), builder:)
    files = {
      File.join(archive.prefix, "bin", "ruby") => "ruby",
      File.join(archive.deps, "lib", "pkgconfig", "openssl.pc") => "prefix=#{archive.deps}\nlibdir=#{archive.deps}/lib\n",
      File.join(archive.deps, "lib", "libffi.la") => "libdir='#{archive.deps}/lib'\n",
      File.join(archive.gmp.prefix, "lib", "libgmp.so.10") => "gmp",
      File.join(archive.build_dir, "sources", "ruby", "gems", "bundled_gems") => "minitest 5.0\n",
      File.join(archive.build_dir, "sources", "ruby", "main.o") => "main",
    }
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, text)
    end
    archive
  end

  # The block's value, with what it prints held back.
  def quietly
    result = nil
    capture_subprocess_io { result = yield }
    result
  end

  def test_the_key_follows_the_pins_the_ruby_is_built_from
    key = builder.ruby_key.digest

    refute_equal(key, builder(moved(%w[ruby version], "4.0.1")).ruby_key.digest)
    refute_equal(key, builder(moved(%w[musl-ruby openssl version], "1.1.2")).ruby_key.digest)
    refute_equal(key, builder(moved(%w[musl version], "1.0.1")).ruby_key.digest)
    opt_in = builder(opt_in: true).ruby_key.digest
    refute_equal(key, opt_in)
    refute_equal(opt_in, builder(moved(%w[musl version], "1.0.1"), opt_in: true).ruby_key.digest)
    refute_equal(opt_in, builder(moved(%w[libxcrypt version], "1.2.4"), opt_in: true).ruby_key.digest)
    refute_equal(opt_in, builder(moved(%w[gmp version], "1.0.1"), opt_in: true).ruby_key.digest)
    arm = builder(name: "aarch64-linux", opt_in: true).ruby_key.digest
    refute_equal(arm, builder(moved(%w[gmp version], "1.0.1"), name: "aarch64-linux", opt_in: true).ruby_key.digest)
  end

  def test_the_key_leaves_out_pins_the_ruby_is_not_built_from
    key = builder.ruby_key.digest

    assert_equal(key, builder(moved(%w[llvm-mingw version], "20261201")).ruby_key.digest)
    assert_equal(key, builder(moved(%w[libxcrypt version], "1.2.4")).ruby_key.digest)
    assert_equal(key, builder(moved(%w[gmp version], "1.0.1")).ruby_key.digest)
  end

  # A caller's map may list musl's functions for no ruby.
  def test_the_key_leaves_out_musl_where_the_map_lists_none_of_its_code
    with_map(libxcrypt: true, musl: false) do
      assert_equal(builder(opt_in: true).ruby_key.digest, builder(moved(%w[musl version], "1.0.1"), opt_in: true).ruby_key.digest)
    end
  end

  def test_the_key_reads_the_build_of_ruby_and_not_the_license_records
    inputs = RubyBuilder::BuiltRuby::INPUTS.values.flatten

    assert_includes(inputs, "tasks/ruby_builder/ruby_build.rb")
    assert_includes(inputs, "tasks/ruby_archive.rb")
    refute(inputs.any? { |glob| File.fnmatch?(glob, "inputs/licenses.yml") })
  end

  # What RubyBuild and RubyArchive read from other files than their own:
  # the option that keeps Ruby's configure from fetching, in mobile.rb,
  # Linux.build_libxcrypt, the pruning, the CA bundle the Ruby holds,
  # Outfit's patches to Ruby's source and to OpenSSL's and the code that
  # applies them, what a builder runs and fetches with, the macOS floor,
  # and the readers of binaries.
  READ_BY_THE_BUILD_OF_RUBY = %w[
    tasks/ruby_builder/patches.rb
    patches/lib/series.rb
    patches/4.1/series.yml
    patches/4.1/ruby-embed-ssl-cert-file.patch
    patches/openssl/3.5/series.yml
    patches/openssl/3.5/system-default-cert-paths.patch
    tasks/ruby_builder/mobile.rb
    tasks/ruby_builder/crypt.c
    tasks/ruby_builder/crypt.rb
    tasks/ruby_builder/linux.rb
    tasks/ruby_builder/pruning.rb
    tasks/ruby_builder/ca_bundle.rb
    tasks/ruby_builder.rb
    tasks/download_cache.rb
    lib/outfit/platform.rb
    lib/outfit/binary.rb
    lib/outfit/binary/readers.rb
    lib/outfit/download.rb
  ].freeze

  def test_the_key_follows_each_file_the_build_of_ruby_reads_from
    root = File.join(@work, "checkout")
    RubyBuilder::BuiltRuby::INPUTS.values.flatten.each do |glob|
      Dir.glob(glob, base: RubyBuilder::ROOT).each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(root, file)))
        FileUtils.cp(File.join(RubyBuilder::ROOT, file), File.join(root, file))
      end
    end
    digest = lambda do
      RubyBuilder::Key.new(root:, describing: "ruby", toolchain: {}, inputs: RubyBuilder::BuiltRuby::INPUTS, left_out: {}).digest
    end

    READ_BY_THE_BUILD_OF_RUBY.each do |file|
      before = digest.call
      File.write(File.join(root, file), "# changed\n", mode: "a")

      refute_equal before, digest.call, "the key leaves out #{file}, which the build of Ruby reads"
    end
  end

  def test_each_platform_has_a_key_of_its_own
    refute_equal(builder.ruby_key.digest, builder(name: "aarch64-linux").ruby_key.digest)
  end

  def test_a_ruby_no_build_kept_is_not_unpacked
    builder = self.builder
    archive = built(builder, "here")

    refute(RubyBuilder::BuiltRuby.new(builder, folder: @store).unpack(builder.ruby_key, archive))
    assert_path_exists(archive.prefix)
  end

  # An opt-in ruby's Ruby, which keeps GMP beside it.
  def test_a_kept_ruby_unpacks_into_another_folder_with_its_libraries_found_there
    builder = self.builder(opt_in: true)
    store = RubyBuilder::BuiltRuby.new(builder, folder: @store)
    key = builder.ruby_key
    quietly { store.keep(key, built(builder, "there")) }
    elsewhere = RubyArchive.new(platform: builder.platform, work: File.join(@work, "elsewhere"), builder:)
    FileUtils.mkdir_p(File.join(elsewhere.build_dir, "stale"))

    assert(quietly { store.unpack(key, elsewhere) })
    assert_equal("ruby", File.read(File.join(elsewhere.prefix, "bin", "ruby")))
    assert_equal("prefix=#{elsewhere.deps}\nlibdir=#{elsewhere.deps}/lib\n",
      File.read(File.join(elsewhere.deps, "lib", "pkgconfig", "openssl.pc")))
    assert_equal("libdir='#{elsewhere.deps}/lib'\n", File.read(File.join(elsewhere.deps, "lib", "libffi.la")))
    assert_equal(%w[minitest], elsewhere.bundled_gems)
    assert_path_exists(File.join(elsewhere.gmp.prefix, "lib", "libgmp.so.10"))
    refute_path_exists(File.join(elsewhere.build_dir, "stale"))
  end

  # The folder a kept Ruby was built in is where it is unpacked, as when a
  # build unpacks into the folder it built in: nothing in it names another.
  def test_a_kept_ruby_unpacked_into_the_folder_it_was_built_in_keeps_the_names_its_files_hold
    builder = self.builder
    store = RubyBuilder::BuiltRuby.new(builder, folder: @store)
    key = builder.ruby_key
    archive = built(builder, "there")
    quietly { store.keep(key, archive) }

    assert(quietly { store.unpack(key, archive) })
    assert_equal("prefix=#{archive.deps}\nlibdir=#{archive.deps}/lib\n", File.read(File.join(archive.deps, "lib", "pkgconfig", "openssl.pc")))
  end

  # A link to a file is left as it is, and so is a file that names no
  # folder of the build: only a file that names one is rewritten. The
  # folder is relocated where it stands, since a tar on Windows makes no
  # link.
  def test_relocating_a_ruby_rewrites_the_files_that_name_the_build_folder_and_no_others
    store = RubyBuilder::BuiltRuby.new(builder, folder: @store)
    folder = File.join(@work, "here")
    pkgconfig = File.join(folder, "lib", "pkgconfig")
    FileUtils.mkdir_p(pkgconfig)
    File.write(File.join(folder, RubyBuilder::BuiltRuby::BUILT_IN), "/built/there")
    File.write(File.join(pkgconfig, "openssl.pc"), "prefix=/built/there\n")
    File.write(File.join(pkgconfig, "plain.pc"), "Name: plain\n")
    File.symlink("openssl.pc", File.join(pkgconfig, "linked.pc"))

    store.__send__(:relocate, folder)

    assert_equal("prefix=#{folder}\n", File.read(File.join(pkgconfig, "openssl.pc")))
    assert_equal("Name: plain\n", File.read(File.join(pkgconfig, "plain.pc")))
    assert_equal("openssl.pc", File.readlink(File.join(pkgconfig, "linked.pc")))
  end

  # Another build can remove an archive after the one that unpacks it
  # found it, so a file that is gone is a flaw of the archive too.
  def test_an_archive_that_cannot_be_read_is_a_flaw_naming_why
    store, key, = kept_ruby
    File.delete(store.path(key))

    assert_match(/\Acannot be read \(No such file or directory/, store.__send__(:flaw, key))
  end

  # A builder that records the commands it runs.
  def recording(builder)
    commands = []
    run = builder.method(:run)
    builder.define_singleton_method(:run) do |*command, **options|
      commands << command.reject { |part| part.is_a?(Hash) }
      run.call(*command, **options)
    end
    commands
  end

  # A Ruby kept from one build folder, and a folder to unpack it into.
  def kept_ruby
    builder = self.builder
    store = RubyBuilder::BuiltRuby.new(builder, folder: @store)
    key = builder.ruby_key
    quietly { store.keep(key, built(builder, "there")) }
    elsewhere = RubyArchive.new(platform: builder.platform, work: File.join(@work, "elsewhere"), builder:)
    [store, key, elsewhere]
  end

  # Unpacks, and returns what it returned and what it wrote to standard
  # error.
  def unpacking(store, key, archive)
    result = nil
    _, err = capture_subprocess_io { result = store.unpack(key, archive) }
    [result, err]
  end

  # A Ruby that cannot be unpacked is no reason to fail the build: the
  # build compiles Ruby, and the next one keeps it.
  def assert_dropped(store, key, archive)
    result, err = unpacking(store, key, archive)

    refute(result)
    assert_match(/Ruby is compiled/, err)
    refute_path_exists(store.path(key))
    refute_path_exists(store.checksum_path(key))
  end

  def test_a_kept_ruby_has_its_sha256_beside_it
    store, key, = kept_ruby

    assert_equal(Digest::SHA256.file(store.path(key)).hexdigest, File.read(store.checksum_path(key)).strip)
  end

  def test_a_ruby_whose_archive_is_cut_short_is_dropped
    store, key, elsewhere = kept_ruby
    File.truncate(store.path(key), File.size(store.path(key)) / 2)
    File.write(store.checksum_path(key), Digest::SHA256.file(store.path(key)).hexdigest)

    assert_dropped(store, key, elsewhere)
  end

  def test_a_ruby_whose_archive_is_not_the_one_recorded_is_dropped
    store, key, elsewhere = kept_ruby
    File.write(store.checksum_path(key), "0" * 64)

    assert_dropped(store, key, elsewhere)
  end

  def test_a_ruby_with_no_record_is_dropped
    store, key, elsewhere = kept_ruby
    File.delete(store.checksum_path(key))

    assert_dropped(store, key, elsewhere)
  end

  def test_a_kept_ruby_is_unpacked_without_its_archives_owners
    store, key, elsewhere = kept_ruby
    commands = recording(store.instance_variable_get(:@builder))
    quietly { store.unpack(key, elsewhere) }

    assert(commands.any? { |command| command.first == "tar" && command.include?("-xzf") && command.include?("--no-same-owner") }, commands.inspect)
  end

  # GNU tar reads the "C:" of C:/cache/x.tar.gz as a remote host, so tar
  # is given the archive's file name and run in its folder.
  def test_tar_names_the_archive_by_its_file_name_from_its_own_folder
    builder = self.builder
    ran = []
    run = builder.method(:run)
    builder.define_singleton_method(:run) do |*command, **options|
      ran << [command, options[:chdir]]
      run.call(*command, **options)
    end
    store = RubyBuilder::BuiltRuby.new(builder, folder: @store)
    key = builder.ruby_key
    quietly do
      store.keep(key, built(builder, "there"))
      store.unpack(key, RubyArchive.new(platform: builder.platform, work: File.join(@work, "elsewhere"), builder:))
    end
    tars = ran.select { |command, _| command.first == "tar" }

    assert_equal 2, tars.size
    tars.each do |command, folder|
      assert_equal File.basename(command[2]), command[2], command.inspect
      assert_equal @store, folder, command.inspect
    end
  end

  # Builds in containers, whose process numbers repeat from one to the
  # next, may keep the same Ruby at once.
  def test_each_keep_writes_its_partial_file_under_a_random_name
    builder = self.builder
    commands = recording(builder)
    store = RubyBuilder::BuiltRuby.new(builder, folder: @store)
    2.times { quietly { store.keep(builder.ruby_key, built(builder, "new")) } }
    partials = commands.filter_map { |command| command[2] if command.first == "tar" && command[1] == "-czf" }

    assert_equal 2, partials.uniq.size, partials.inspect
    partials.each { |partial| refute_match(/\.#{Process.pid}\.part\z/, partial) }
  end

  def test_keeping_a_ruby_removes_the_stale_partial_files_of_its_platform_and_no_others
    FileUtils.mkdir_p(@store)
    stale, fresh, other = [
      ["x86_64-linux", "a", 2 * 60 * 60],
      ["x86_64-linux", "b", 0],
      ["aarch64-linux", "c", 2 * 60 * 60],
    ].map do |platform, digit, age|
      File.join(@store, "ruby-#{platform}-#{digit * 64}.tar.gz.#{digit * 16}.part").tap do |path|
        File.write(path, "partial")
        File.utime(Time.now - age, Time.now - age, path)
      end
    end
    builder = self.builder
    quietly { RubyBuilder::BuiltRuby.new(builder, folder: @store).keep(builder.ruby_key, built(builder, "new")) }

    refute_path_exists(stale)
    assert_path_exists(fresh)
    assert_path_exists(other)
  end

  # A build writes an archive's record before it renames the archive into
  # place, so a record with no archive is a crashed build's once it has
  # sat for STALE seconds, and a running build's before.
  def test_keeping_a_ruby_removes_the_stale_records_with_no_archive_of_its_platform_and_no_others
    FileUtils.mkdir_p(@store)
    record = lambda do |platform, digit, age, archive: false|
      File.join(@store, "ruby-#{platform}-#{digit * 64}.tar.gz").tap do |path|
        File.write(path, "archive") if archive
        File.write("#{path}.sha256", "#{'0' * 64}\n")
        File.utime(Time.now - age, Time.now - age, "#{path}.sha256")
      end
    end
    stale = record.call("x86_64-linux", "a", 2 * 60 * 60)
    kept = [
      record.call("x86_64-linux", "b", 0),
      record.call("x86_64-linux", "c", 2 * 60 * 60, archive: true),
      record.call("aarch64-linux", "d", 2 * 60 * 60),
    ]
    builder = self.builder
    quietly { RubyBuilder::BuiltRuby.new(builder, folder: @store).keep(builder.ruby_key, built(builder, "new")) }

    refute_path_exists("#{stale}.sha256")
    kept.each { |archive| assert_path_exists("#{archive}.sha256") }
  end

  def test_the_archive_is_named_for_the_platform_and_the_digest
    builder = self.builder

    assert_equal(File.join(@store, "ruby-x86_64-linux-#{builder.ruby_key.digest}.tar.gz"),
      RubyBuilder::BuiltRuby.new(builder, folder: @store).path(builder.ruby_key))
  end

  def test_the_folder_keeps_each_platforms_rubies_used_last
    others = { "aarch64-linux" => "a", "x86_64-linux-musl" => "b" }.map do |name, digit|
      File.join(@store, "ruby-#{name}-#{digit * 64}.tar.gz")
    end
    old = (1..RubyBuilder::BuiltRuby::KEPT).map do |age|
      File.join(@store, "ruby-x86_64-linux-#{age.to_s * 64}.tar.gz").tap do |path|
        FileUtils.mkdir_p(@store)
        File.write(path, "old")
        File.utime(Time.now - (age * 60), Time.now - (age * 60), path)
      end
    end
    others.each { |path| File.write(path, "other") }
    old.each { |path| File.write("#{path}.sha256", "0" * 64) }
    builder = self.builder
    kept = quietly { RubyBuilder::BuiltRuby.new(builder, folder: @store).keep(builder.ruby_key, built(builder, "new")) }

    assert_path_exists(kept)
    old.take(RubyBuilder::BuiltRuby::KEPT - 1).each { |path| assert_path_exists(path) }
    refute_path_exists(old.last)
    refute_path_exists("#{old.last}.sha256")
    assert_path_exists("#{old.first}.sha256")
    others.each { |path| assert_path_exists(path) }
  end

  def test_the_folder_is_beside_the_downloads
    assert_equal(File.expand_path("/cache/outfit/rubies"), RubyBuilder::BuiltRuby.folder({ "XDG_CACHE_HOME" => File.expand_path("/cache") }))
  end
end
