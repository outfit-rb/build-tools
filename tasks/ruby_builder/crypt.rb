# frozen_string_literal: true

require "fileutils"
require "yaml"

class RubyBuilder
  # String#crypt in a glibc Linux ruby. From Ruby 4.1 the method calls
  # crypt_r wherever Ruby's configure finds one, and raises
  # NotImplementedError elsewhere. An opt-in ruby's calls libxcrypt's
  # (Linux.build_libxcrypt), whose license, LGPL-2.1-or-later,
  # licensing.md allows in no default ruby. A default ruby's calls musl's
  # hash functions, which are under the MIT license, the 2-clause and
  # 3-clause BSD licenses, and statements that put them in the public
  # domain, compiled into its libruby with the crypt_r of crypt.c.
  #
  # Ruby 4.2 removes the method. A ruby of 4.2 or later needs neither
  # library: drop them, and this class, with the last ruby of 4.1.
  class Crypt
    # The pin of inputs/sources.yml, and the id of the license map's entry
    # that describes the code.
    PIN = "musl"
    ENTRY = "musl-crypt"

    # The static library, which holds the code only as long as Ruby's
    # build runs, by the option that links it. Its name is no libcrypt's,
    # so that nothing can take the building computer's for it.
    LINK = "-lmuslcrypt"
    ARCHIVE = "libmuslcrypt.a"

    # What Ruby's configure takes to find crypt_r in the static library
    # and no crypt(3) of the building computer's: LINK among its LIBS,
    # with which it looks for each function, and the cached answers that
    # no libcrypt has crypt and that nothing else does.
    CONFIGURE = %w[ac_cv_lib_crypt_crypt=no ac_cv_func_crypt=no].freeze

    # The crypt_r that calls musl's functions.
    FRONT = File.join(__dir__.to_s, "crypt.c")

    # musl's hash functions, in src/crypt/ of its source.
    SOURCES = %w[crypt_des.c crypt_md5.c crypt_blowfish.c crypt_sha256.c crypt_sha512.c].freeze

    # The notices of those files, which every ruby that holds their code
    # carries.
    NOTICES = File.join(ROOT, "inputs", "notices", "musl-crypt")

    # The limits of musl's SHA-2 functions that libxcrypt's don't have, as
    # the lines that define them, each with the line that takes its place:
    # the bytes of a key, and the rounds.
    LIMITS = {
      "#define KEY_MAX 256\n" => "#define KEY_MAX 511\n",
      "#define ROUNDS_MAX 9999999\n" => "#define ROUNDS_MAX 999999999\n",
    }.freeze
    LIMITED = %w[crypt_sha256.c crypt_sha512.c].freeze

    # How the code is compiled: for a shared library, with no symbol
    # that libruby would export, since a program or gem beside Ruby may
    # link a libcrypt of its own; with the aliasing musl's build allows;
    # and with the protections Ruby's configure compiles Ruby with. musl's
    # headers mark a function "hidden" with a macro of musl's.
    FLAGS = %w[-O2 -fPIC -fvisibility=hidden -fno-strict-aliasing -fstack-protector-strong -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=2 -Dhidden=].freeze

    # One call of String#crypt, and what both rubies give for it: the
    # hash, or the class of the error it raises.
    Case = Data.define(:format, :key, :setting, :result)

    # A call for each kind of salt that both rubies read, among them those
    # that musl's own crypt_r reads otherwise than libxcrypt's: keys and
    # rounds past musl's limits, and settings that are malformed.
    CASES = [
      ["traditional DES", "password", "ab", "abJnggxhB/yWI"],
      ["extended DES", "password", "_J9..CCCC", "_J9..CCCC.MOp/ZbelpA"],
      ["MD5", "password", "$1$saltsalt$", "$1$saltsalt$qjXMvbEw8oaL.CzflDtaK/"],
      ["bcrypt (2a)", "password", "$2a$05$CCCCCCCCCCCCCCCCCCCCC.", "$2a$05$CCCCCCCCCCCCCCCCCCCCC.aDV7CQarKHMuNfh2oJkFzsHZya4whFe"],
      ["bcrypt (2b)", "password", "$2b$05$CCCCCCCCCCCCCCCCCCCCC.", "$2b$05$CCCCCCCCCCCCCCCCCCCCC.aDV7CQarKHMuNfh2oJkFzsHZya4whFe"],
      ["bcrypt (2x)", "password", "$2x$05$CCCCCCCCCCCCCCCCCCCCC.", "$2x$05$CCCCCCCCCCCCCCCCCCCCC.aDV7CQarKHMuNfh2oJkFzsHZya4whFe"],
      ["bcrypt (2y)", "password", "$2y$05$CCCCCCCCCCCCCCCCCCCCC.", "$2y$05$CCCCCCCCCCCCCCCCCCCCC.aDV7CQarKHMuNfh2oJkFzsHZya4whFe"],
      ["SHA-256", "password", "$5$saltsalt$", "$5$saltsalt$gOjOtoMpVhru2uyjeJSEc/JaLQWOXMNmlOnj6T4AtC."],
      ["SHA-512", "password", "$6$saltsalt$", "$6$saltsalt$qFmFH.bQmmtXzyBY0s9v7Oicd2z4XSIecDzlB5KiA2/jctKu9YterLp8wwnSq.qc.eoxqOmSuNp2xS0ktL3nh/"],
      ["SHA-256 of 257 bytes", "k" * 257, "$5$saltsalt$", "$5$saltsalt$o4RJi4duWZiKK21RL9kOGnGG0mz7waeRX8FaLy0lJR1"],
      ["SHA-512 of 257 bytes", "k" * 257, "$6$saltsalt$", "$6$saltsalt$cpwgnoCIaAgQLb72OVbxiy4kUr0FfL6axOBdzlXyVg3PZN5NlxQ6/inx6T7hDERFTAlsHFQMEwFf3KicjRD1/0"],
      ["a key of 512 bytes", "k" * 512, "$6$saltsalt$", "Errno::ERANGE"],
      ["10 rounds", "password", "$5$rounds=10$saltsalt$", "Errno::EINVAL"],
      ["a salt that is no base64", "password", "!!", "Errno::EINVAL"],
      ["a prefix of no format", "password", "$1", "Errno::EINVAL"],
    ].map { |format, key, setting, result| Case.new(format:, key:, setting:, result:) }.freeze

    # Prints what String#crypt gives for each key and setting of its
    # arguments, a line for each, and nothing in a Ruby without the method.
    # A Ruby whose configure found no crypt_r has the method, and it raises
    # NotImplementedError.
    SCRIPT = <<~RUBY
      exit unless String.instance_methods(false).include?(:crypt)
      ARGV.each_slice(2) do |key, setting|
        puts key.crypt(setting)
      rescue SystemCallError, NotImplementedError => e
        puts e.class
      end
    RUBY

    # Whether the ruby of the platform named +platform+, or with +opt_in+
    # its opt-in ruby, holds musl's functions: whether the license map
    # +map+ lists their entry for that ruby (LicenseAudit.entries), so that
    # a caller whose map doesn't list them builds its rubies without them.
    def self.held?(platform, opt_in:, map: YAML.safe_load_file(LicenseAudit::MAP))
      LicenseAudit.entries(map, platform, opt_in:).any? { |entry| entry.fetch("id") == ENTRY }
    end

    # Fails unless String#crypt gives the result of each of CASES in the
    # Ruby whose program is +ruby+, run by +builder+, and says each.
    def self.check(builder, ruby)
      found = builder.capture(ruby, "-W0", "-e", SCRIPT, *CASES.flat_map { |each| [each.key, each.setting] }).lines(chomp: true)
      return puts("#{builder.platform}: this Ruby has no String#crypt") if found.empty?

      CASES.zip(found) { |each, result| puts "#{builder.platform}: String#crypt, #{each.format}: #{each.setting} gives #{result}" }
      wrong = CASES.zip(found).reject { |each, result| each.result == result }
      raise "#{ruby} has another String#crypt than every glibc ruby: #{wrong.map { |each, result| "#{each.format} gives #{result}, not #{each.result}" }.join('; ')}" unless wrong.empty?
    end

    # +builder+ fetches the pin and runs each step, in +build_dir+.
    def initialize(builder:, build_dir:)
      @builder = builder
      @build_dir = build_dir
    end

    # Compiles crypt.c and musl's hash functions into a static library in
    # #prefix, with the crypt.h they and Ruby are compiled against, and
    # returns the prefix.
    def build
      FileUtils.rm_rf([source, prefix])
      FileUtils.mkdir_p([source, File.join(prefix, "include"), File.join(prefix, "lib")])
      @builder.run("tar", "-xzf", @builder.fetch_pin(@builder.sources.fetch(PIN)), "-C", source, "--strip-components=1", "--no-same-owner")
      FileUtils.cp(File.join(source, "include", "crypt.h"), File.join(prefix, "include"))
      functions = SOURCES.map { |name| File.join(source, "src", "crypt", name) }
      check_notices(functions)
      LIMITED.each { |name| raise_limits(File.join(source, "src", "crypt", name)) }
      objects = [FRONT, *functions].map { |file| compile(file) }
      @builder.run("ar", "rcs", File.join(prefix, "lib", ARCHIVE), *objects)
      prefix
    end

    # The prefix that Ruby's configure finds the library and its header in.
    def prefix
      File.join(@build_dir, "musl-crypt-prefix")
    end

    private def source
      File.join(@build_dir, "musl")
    end

    # Fails when one of +files+ has a copyright line that NOTICES lack.
    # musl's COPYRIGHT doesn't name each one, and a move of the pin brings
    # files that nobody has read.
    private def check_notices(files)
      carried = Dir.glob(File.join(NOTICES, "*")).map { |path| File.binread(path) }.join
      lacking = files.flat_map do |path|
        lines = File.binread(path).scan(/copyright \(c\)[^\n]*/i).reject { |line| carried.include?(line) }
        lines.map { |line| "#{File.basename(path)}: #{line}" }
      end
      raise "inputs/notices/musl-crypt/ lacks the notice of #{lacking.join('; ')}" unless lacking.empty?
    end

    # Puts the limits of LIMITS in the file at +path+, and fails when a
    # release of musl defines one another way.
    private def raise_limits(path)
      text = File.binread(path)
      LIMITS.each { |limit, raised| text.sub!(limit, raised) or raise "#{path} has no line #{limit.chomp.inspect}" }
      File.binwrite(path, text)
    end

    private def compile(file)
      object = File.join(source, "#{File.basename(file, '.c')}.o")
      @builder.run(@builder.cc, *FLAGS, "-I#{File.join(prefix, 'include')}", "-c", file, "-o", object)
      object
    end
  end
end
