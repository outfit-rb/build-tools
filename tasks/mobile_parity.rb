# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require_relative "parity"

# The mobile check: apps built as a developer builds them, with fledge ios project
# and fledge android project, their projects built with xcodebuild and
# Gradle, and run in the iOS Simulator, on an iPhone and an iPad, and on
# Android emulators, each app's output read back the way an app's
# reaches its developer: from the system log the embedding API forwards
# it to (os_log, logcat).
#
# The apps (APPS) are examples/hello; examples/basket, a shopping list
# whose Ruby draws it with each phone's own widgets, through its own
# bridge to UIKit on iOS and its own calls to Java on Android,
# and which stays open, as a real app does; test/fixtures/mobile_app, whose pure-Ruby
# gems Bundler sets up; test/fixtures/native_phone, whose gem has a C and C++
# extension compiled for the phone,
# linked into the app on iOS and a file Ruby loads on Android;
# test/fixtures/cmake_phone, whose gem's
# extconf.rb builds a C++ library with CMake for each of the phone's
# targets, and whose Android host loads the native libraries a host may
# name in a fixed list; test/fixtures/rake_phone,
# whose path gem, rakesum, builds its C extensions from a Rakefile, with
# mkmf, as digest-crc's does; test/fixtures/rust_phone,
# whose gem's Rust extension, with no crates, Cargo builds for each of
# the phone's targets; test/fixtures/ffi_phone, whose gem, tally,
# builds the library it carries from its Makefile, and which calls C
# through Fiddle, with a Ruby block as a callback;
# test/fixtures/ffi_library_phone, whose gem, glaze, builds a library
# for Fiddle to open from a Rakefile that needs kiln, a gem with a C
# extension of its own, which the app carries as a framework of its own
# on iOS and a native library of its own on Android; a script that requires json and csv, a bundled
# gem, parses with prism, a bundled gem whose extension compiles its own
# libprism, and
# reaches a server of the check's own over HTTPS
# (test/fixtures/mobile_hello); on Android, an app that runs the command
# of a gem its lockfile locks, and no runtime has, by its name
# (test/fixtures/mobile_commands); test/fixtures/sdl_phone, a game whose
# host is SDL3's, as a Lota game's is, which the check builds SDL3 for and
# touches; test/fixtures/time_zones, whose report of what Time and a gem's
# zone data answer in named zones is compared with the same app's under
# bundle exec ruby main.rb on this computer; and the parity probe (test/fixtures/parity), whose report is compared
# with the same main.rb under the desktop Ruby of the computer that runs the
# simulator (the runtime's own, as the desktop parity check runs it). The report is one
# long line, which the log holds as several entries in a row
# (MobileParity.report). Every difference from the desktop Ruby is justified in
# Parity::JUSTIFIED for the mobile targets, or fails.
#
#   ruby tasks/mobile_parity.rb ios RUNTIMES_DIR
#   ruby tasks/mobile_parity.rb android-build RUNTIMES_DIR
#   ruby tasks/mobile_parity.rb android
#   ruby tasks/mobile_parity.rb android-check APK
#   ruby tasks/mobile_parity.rb android-bundle AAB
#
# APPS=PATH,... in the environment builds and runs only the apps of
# those paths, such as APPS=examples/basket, to prove one app alone.
class MobileParity
  ROOT = Parity::ROOT

  # An app the check builds and runs: its project, the name and
  # identifier its fledge.kdl gives it, the line it must print, or nil
  # for the parity probe, whose report is compared instead, the phones
  # it runs on (default: both), whether it asks the check's HTTPS
  # server (HTTPS; default: no), the other lines it must print, if any,
  # a pattern or several (+also+), whether it stays open, as a real app
  # does, so that its line, not its program's end, finishes its run
  # (default: no), and an item a person adds once it shows its list, and
  # then removes (+adds+): the Android check types it into the app's
  # field, presses Enter, and long-presses its row, and the iOS check's
  # UI test types it, presses Return, and swipes its row away; whether
  # SDL3 is built for the phone first, for an app whose gem links it
  # (+sdl3+, test/fixtures/sdl_phone/sdl3/build.sh); a command, run from
  # the repository's root, that lays the app's project out before it is
  # built (+prepare+, as .github/scripts/lota-pop.sh lays out Pop's clone
  # of Lota and its host); the options a gem's build takes, by gem name, as
  # Bundler's build options, with the app's folder where %<app>s is
  # (+build_options+); whether the app hides the system bars
  # (+fullscreen+), which makes Android cover it with a confirmation
  # until a person taps "Got it", so that the Android check confirms it
  # first, as it does for an app that takes a touch; and the line of an
  # app that waits for a touch (+touches+, +touched+): the Android check
  # taps the screen once the app has logged the line +touches+ matches,
  # and again every few seconds until it has logged the one +touched+
  # matches, which says the app took a touch (the first tap may come
  # before the app's window takes input); on iOS the app's own UI test,
  # host/ios/UITests/TapTest.m, launches the app and taps it, so there
  # the lines only say the app takes a touch.
  # An app whose +facts+ is true prints no line to match (its +prints+ is
  # nil, as the probe's is) but a report of facts with no path in it,
  # which the check compares as it is with the report of the same app
  # under bundle exec ruby main.rb on this computer, with its gems
  # installed (MobileParity#compare_facts), as it compares the
  # probe's, but with no environment of the phone's to compare.
  class App < Data.define(:path, :name, :identifier, :prints, :phones, :https, :also, :stays_open, :adds, :sdl3, :touches, :touched, :prepare, :build_options, :fullscreen, :facts)
    def initialize(path:, name:, identifier:, prints:, phones: %w[ios android], https: false, also: nil, stays_open: false, adds: nil,
      sdl3: false, touches: nil, touched: nil, prepare: nil, build_options: {}, fullscreen: false, facts: false
    )
      super
    end

    # Whether what the app logged, +entries+, finishes its run: its
    # status, or for an app that stays open, its line.
    def finished?(entries)
      !MobileParity.status(entries).nil? || (stays_open && entries.any? { |entry| entry.match?(prints) })
    end
  end

  # What a log entry holds, as the string the app printed: the embedding
  # API writes a NUL byte as +form+, since both logs cut an entry at a
  # NUL (runtime/mobile/output.c, NUL_FORM): 0xC0 0x80 on Android, U+2400
  # on iOS, which a log entry's reader turns back.
  def self.printed(message, form = ANDROID_NUL)
    message.b.gsub(form.b, "\0".b).force_encoding(Encoding::UTF_8)
  end

  ANDROID_NUL = "\xC0\x80"
  IOS_NUL = "␀"

  # What test/fixtures/mobile_hello prints, when the runtime keeps csv a
  # gem, keeps prism a gem whose extension parses, and can reach a server
  # of the check's over HTTPS with the CA certificates it carries, and
  # not with an empty trust store (HTTPS); and, on Android, when
  # YJIT, once the app enables it, writes machine code and runs it, where
  # iOS's Ruby has no YJIT.
  HELLO_LIBRARIES = '\["csv","\d+\.\d+\.\d+"\], prism \d+\.\d+\.\d+ parses 1 \+ 2 as \+, over HTTPS: certificate verify failed with an empty trust store, 200 with the runtime\'s CA certificates'
  HELLO = /\AHello from Ruby 4\.1\.0 on (?:arm64-darwin: #{HELLO_LIBRARIES}, no YJIT|(?:aarch64|x86_64)-linux-android: #{HELLO_LIBRARIES}, YJIT on: fib\(20\) is 6765 in [1-9]\d* bytes of machine code)\z/o

  # The line test/fixtures/sdl_phone prints for each touch that reaches it.
  SDL_TOUCH = /\ASdlDemo touch down at \d+, \d+ in \d+x\d+, frame \d+\z/

  # The apps, each with the project fledge ios project or fledge android
  # project writes for each phone.
  APPS = [
    App.new(path: "examples/hello", name: "Hello", identifier: "com.setdef.fledge.Hello",
      prints: /\AHello from Ruby 4\.1\.0 on (?:arm64-darwin|aarch64-linux-android|x86_64-linux-android)\z/),
    App.new(path: "test/fixtures/mobile_app", name: "Mobile App", identifier: "com.setdef.fledge.MobileApp",
      prints: /\AMobileApp 1\.2\.3 says hello through phrasebook 1\.0\.0 and glossary 1\.0\.0, set up by Bundler\z/),
    App.new(path: "test/fixtures/native_phone", name: "NativePhone", identifier: "com.setdef.fledge.NativePhone",
      prints: /\ANativePhone adds 5 and totals 10 with a C extension \(C and C\+\+\) on (?:arm64-darwin|aarch64-linux-android|x86_64-linux-android)\z/),
    App.new(path: "test/fixtures/cmake_phone", name: "CmakePhone", identifier: "com.setdef.fledge.CmakePhone",
      prints: /\ACmakePhone totals 10 in C\+\+ that CMake \d+\.\d+\.\d+ built for (?:iOS(?: Simulator)? on arm64, on arm64-darwin|Android on (?:arm64, on aarch64|x86_64, on x86_64)-linux-android)\z/),
    App.new(path: "test/fixtures/rake_phone", name: "RakePhone", identifier: "com.setdef.fledge.RakePhone",
      prints: /\ARakePhone: Adler-32 of hello is 62c0215 and Fletcher-16 is 2d16, from rakesum's Rakefile, on (?:arm64-darwin|aarch64-linux-android|x86_64-linux-android)\z/),
    App.new(path: "test/fixtures/rust_phone", name: "RustPhone", identifier: "com.setdef.fledge.RustPhone",
      prints: /\ARustPhone totals 10 in Rust built for (?:ios on aarch64, on arm64-darwin|android on (?:aarch64, on aarch64|x86_64, on x86_64)-linux-android)\z/),
    App.new(path: "test/fixtures/ffi_phone", name: "FfiPhone", identifier: "com.setdef.fledge.FfiPhone",
      prints: /\AFfiPhone: tally 1\.0\.0 sums 6, and fiddle 1\.1\.8 sorts \[1, 2, 3\] with a Ruby block, on (?:arm64-darwin|aarch64-linux-android|x86_64-linux-android)\z/),
    App.new(path: "test/fixtures/ffi_library_phone", name: "FfiLibraryPhone", identifier: "com.setdef.fledge.FfiLibraryPhone",
      prints: %r{\AFfiLibraryPhone: glaze 1\.0\.0 fires cone 6 at 1263 degrees from (?:aarch64-darwin/libglaze_ext\.bundle|(?:aarch64|x86_64)-linux/libglaze_ext\.so), on (?:arm64-darwin|aarch64-linux-android|x86_64-linux-android)\z}),
    App.new(path: "test/fixtures/mobile_hello", name: "MobileHello", identifier: "com.setdef.fledge.MobileHello", prints: HELLO, https: true,
      also: /\ANUL: before\0after\z/),
    App.new(path: "test/fixtures/mobile_commands", name: "MobileCommands", identifier: "com.setdef.fledge.MobileCommands",
      prints: /\AMobileCommands runs chores by name \(1\.0\.0\), from a shell \(1\.0\.0\), and with ruby -S \(1\.0\.0\), with Bundler's chores 1\.0\.0, on (?:aarch64|x86_64)-linux-android\z/,
      phones: %w[android]),
    App.new(path: "test/fixtures/parity", name: "Parity", identifier: "com.setdef.fledge.Parity", prints: nil),
    App.new(path: "test/fixtures/time_zones", name: "TimeZones", identifier: "com.setdef.fledge.TimeZones", prints: nil, facts: true),
    App.new(path: "examples/basket", name: "Basket", identifier: "com.setdef.fledge.Basket",
      prints: /\ABasket shows \d+ items?\z/, stays_open: true, adds: "Milk",
      also: [/\ABasket added Milk\z/, /\ABasket removed Milk\z/]),
    App.new(path: "test/fixtures/sdl_phone", name: "SdlPhone", identifier: "com.setdef.fledge.SdlPhone", sdl3: true,
      prints: /\ASdlDemo runs Ruby on (?:the main thread with a stack of 65536|a thread of its own with a stack of 6[5-9]\d{3}) KB, on (?:arm64-darwin|aarch64-linux-android|x86_64-linux-android) with SDL 3\.\d+\.\d+\z/,
      touches: /\ASdlDemo drew 60 frames\z/, touched: SDL_TOUCH,
      also: [/\ASdlDemo recurses [1-9]\d{3} levels deep\z/, SDL_TOUCH, /\ASdlDemo drew \d+ frames in all, after a touch\z/]),
    # Not on iOS yet: Lota 0.8.0's host there is for the iOS runtime of Fledge
    # v0.16.0, whose Ruby is not a framework, and fledge ios project refuses it. Pop
    # joins the iOS job when Lota has a host for this runtime.
    App.new(path: "examples/lota_pop", name: "Pop", identifier: "com.setdef.fledge.Pop", prepare: [".github/scripts/lota-pop.sh", "examples/lota_pop", "phone"],
      build_options: { "lota" => "--with-rice-dir=%<app>s/vendor/cache/rice-4.12.0" },
      prints: /\APop: 3 dots, \d+ popped\z/, stays_open: true, fullscreen: true, phones: %w[android]),
  ].freeze

  # The line the host app of every project fledge ios project or fledge
  # android project writes logs when the app's program ends, with its exit
  # status.
  STATUS = / exited with status (-?\d+)\z/

  # What an app logged: every +entries+ (its lines, in order), for
  # reporting its failures to a person, and its +output+ alone, without
  # the lines of standard error, for reading what it printed. The
  # embedding API forwards each stream through a pipe, read by a thread
  # of its own, so a line of standard error can land anywhere among those
  # of standard output, inside a report included (IOS.messages,
  # Android.messages).
  class Logged < Data.define(:entries, :output)
  end

  # The apps of APPS that run on +phone+, of those whose paths +only+
  # lists, comma-separated, when it is given.
  def self.apps(phone, only: ENV.fetch("APPS", nil))
    paths = only&.split(",")&.map(&:strip)
    APPS.select { |app| app.phones.include?(phone) && (paths.nil? || paths.include?(app.path)) }
  end

  # Writes each app's project for +phone+ into +out+ with fledge ios
  # project or fledge android project, as a developer would, taking the
  # runtime from +runtimes+, and returns each app's project folder: what
  # that command prints on standard output, as what it downloads goes to
  # standard error.
  # The runtime is one this checkout built, which no release lists,
  # so the build is told so (FLEDGE_RUNTIME_DIR_UNCHECKED).
  def self.projects(phone, runtimes:, out:, apps: self.apps(phone), env: {})
    HTTPS.prepare if apps.any?(&:https)
    fledge = [RbConfig.ruby, "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "fledge")]
    sdl3 = nil
    apps.to_h do |app|
      system(*app.prepare, chdir: ROOT, exception: true) if app.prepare
      own = { "FLEDGE_RUNTIME_DIR" => File.expand_path(runtimes), "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1" }
      own["BUNDLE_BUILD__SDL_DEMO"] = "--with-sdl3-builds=#{sdl3 ||= build_sdl3(app, phone, File.join(ROOT, 'tmp', 'sdl3', phone))}" if app.sdl3
      app.build_options.each do |name, options|
        own["BUNDLE_BUILD__#{name.upcase.tr('-', '_')}"] = format(options, app: File.expand_path(app.path, ROOT))
      end
      printed, logged, status = Open3.capture3(env.merge(own), *fledge, phone, "project",
        "-o", out, File.expand_path(app.path, ROOT), chdir: ROOT)
      raise "fledge #{phone} project #{app.path} failed:\n#{printed}#{logged}" unless status.success?

      project = File.expand_path(printed.strip, ROOT)
      HTTPS.trust(phone, project) if app.https
      Environment.record(phone, project) unless app.prints || app.facts
      [app, project]
    end
  end

  # The file in SDL3's build folder that holds the SHA-256 of the script
  # that made it.
  SDL3_STAMP = "build.sh.sha256"

  # Builds SDL3 for +phone+ into +into+ with the app's own script, as a
  # developer does, and returns +into+, which the app's gem
  # finds through Bundler's build options. On Android the script needs
  # ANDROID_NDK_ROOT, which the jobs that build for Android set.
  #
  # SDL3's build takes minutes on a Mac, so CI keeps +into+ between
  # runs, and the script is not run again while +into+ holds the stamp
  # (SDL3_STAMP) of this very script, which has SDL's version and SHA-256.
  def self.build_sdl3(app, phone, into)
    script = File.expand_path(File.join(app.path, "sdl3", "build.sh"), ROOT)
    stamp = File.join(into, SDL3_STAMP)
    digest = Digest::SHA256.file(script).hexdigest
    return into if File.exist?(stamp) && File.read(stamp) == digest

    printed, status = Open3.capture2e("bash", script, phone, into)
    raise "#{script} #{phone} failed:\n#{printed.lines.last(40).join}" unless status.success?

    File.write(stamp, digest)
    into
  end

  # The environment the phone's system gave the parity probe's app,
  # which the probe's ENV is compared with, so that the check sees
  # anything Fledge adds to it, as no desktop's environment could show:
  # a phone starts an app with an environment of its own, which no
  # person's ruby main.rb has. The probe's host logs it, a line for each
  # variable, before it calls anything of Fledge's: the host a
  # phone's project command writes, but for that loop (Environment.record).
  module Environment
    # What begins each of the host's lines.
    LINE = "FLEDGE-ENVIRON "

    # Each host, by the phone it is for: the file fledge ios project or fledge
    # android project writes it to in a project, the line before which the
    # loop goes, and the loop.
    HOSTS = {
      "ios" => [
        "Host/main.m",
        "    if (fledge_ruby_forward_output(",
        "    extern char **environ;\n" \
          "    for (char **variable = environ; *variable != NULL; variable++) os_log(log, \"#{LINE}%{public}s\", *variable);\n",
      ],
      "android" => [
        "src/main/java/org/setdef/fledge/host/MainActivity.java",
        "        IntConsumer exited =",
        "        for (String variable : android.system.Os.environ()) Log.i(tag, \"#{LINE}\" + variable);\n",
      ],
    }.freeze

    # Has the host of the project fledge ios project or fledge android
    # project wrote for +phone+ in +project+ log its environment as it
    # starts.
    def self.record(phone, project)
      file, before, loop = HOSTS.fetch(phone)
      path = File.join(project, file)
      text = File.read(path)
      raise "#{path} no longer has the line #{before.strip}" unless text.scan(before).one?

      File.write(path, text.sub(before, "#{loop}#{before}"))
    end

    # The environment the host logged among +entries+, as a Hash.
    def self.read(entries)
      lines = entries.filter_map { |entry| entry.delete_prefix(LINE) if entry.start_with?(LINE) }
      raise "the probe's host logged no environment" if lines.empty?

      lines.to_h { |line| line.split("=", 2).then { |name, value| [name, value.to_s] } }
    end
  end

  # The log holds no whole report of the probe's: none of its facts can
  # be compared, so none is, and the Android check launches the probe
  # again (Android#check_launch).
  class CutShort < RuntimeError
  end

  # The line the probe prints after its report: the SHA-256 of the
  # report's JSON, in hex. A log can lose an entry from the middle of a
  # long line and leave text that is still JSON (Android's liblog drops
  # an entry when logd's socket is full), so only the digest tells a
  # whole report from one with a piece missing.
  DIGEST = /\AFLEDGE-PARITY-SHA256 ([0-9a-f]{64})\z/

  # The probe's report, from the system log's +entries+ (its lines, in
  # order, those of standard output alone, Logged#output): the entry that
  # begins it, joined with those after it up to the probe's digest
  # (DIGEST), which the joined text must make. The host's line with the
  # app's status may come among them, since the host logs it from Ruby's
  # thread while the embedding API's thread is still logging what Ruby
  # printed, so it is left out. Without a whole report it raises
  # CutShort.
  def self.report(entries)
    start = entries.index { |entry| entry.start_with?("FLEDGE-PARITY ") } or raise CutShort, "the probe printed no report"
    pieces = entries.drop(start).grep_v(STATUS)
    last = pieces.index { |entry| entry.match?(DIGEST) } or
      raise CutShort, "the probe's report ends before it is whole: #{pieces.join.then { |tail| tail[-200..] || tail }}"
    text = pieces.first(last).join.delete_prefix("FLEDGE-PARITY ")
    digest = Digest::SHA256.hexdigest(text)
    printed = pieces.fetch(last)[DIGEST, 1]
    raise CutShort, "the probe's report lost a log entry: its #{text.bytesize} bytes make SHA-256 #{digest}, not #{printed}" unless digest == printed

    JSON.parse(text)
  end

  # The status a host app reported Ruby exited with, or nil before it
  # has.
  def self.status(entries)
    entries.reverse_each { |entry| return Integer(entry[STATUS, 1]) if entry.match?(STATUS) }
    nil
  end

  # What the block reads of a log, once two reads +interval+ seconds
  # apart are the same, or after +limit+ seconds. The host logs the
  # app's status from Ruby's thread while the embedding API's thread may
  # still be logging what Ruby printed last (MobileParity.report), which
  # for a long last burst, as MSpec's summary at the end of a run, takes
  # longer than a moment on a slow emulator.
  def self.settled(interval: 2, limit: 120)
    deadline = Time.now + limit
    last = yield
    loop do
      sleep interval
      current = yield
      return current if current == last || Time.now > deadline

      last = current
    end
  end

  # The names of a UTF-8 locale the reference Ruby tries, in order:
  # en_US.UTF-8, which macOS, most Linux desktops, and CI's runners
  # have, then those Fledge's runtime tries (runtime/launcher/locale.c),
  # of which a stock Ubuntu or a container that generated no locale has
  # C.UTF-8 alone. Ruby sets only LC_CTYPE from the environment (main.c,
  # line 58, at Ruby 4.1.0-preview1), so the name changes nothing the
  # reference shows but the character set, which is UTF-8 under each.
  REFERENCE_LOCALES = %w[en_US.UTF-8 C.UTF-8 C.utf8 UTF-8].freeze

  # The first of REFERENCE_LOCALES this computer has, asked of +ruby+,
  # the reference Ruby: the first under which its
  # Encoding.locale_charmap is UTF-8, as the block, if given, reports
  # it for a LANG. With none, stock Ruby would read every path and
  # argument as US-ASCII, and the check would report that as the
  # phone's difference, so it stops and says so.
  def self.reference_locale(ruby, &charmap)
    charmap ||= lambda do |name|
      IO.popen({ "LANG" => name }, [ruby, "--disable-gems", "-e", "print Encoding.locale_charmap"], unsetenv_others: true, &:read)
    end
    REFERENCE_LOCALES.find { |name| charmap.call(name).casecmp?("UTF-8") } or
      raise "this computer has no UTF-8 locale: #{ruby} reads text as UTF-8 under none of LANG=#{REFERENCE_LOCALES.join(', ')}. " \
        "Generate one, such as C.UTF-8, for the reference Ruby to run in as a person's Ruby does"
  end

  # The environment the reference Ruby, +ruby+, runs main.rb in: a
  # person's, with the UTF-8 locale +locale+, a home folder of its own
  # in +work+, and the caller's PATH with that Ruby's bin folder first,
  # as a developer's shell has it (Parity#developer), but nothing else
  # of the caller's own Ruby, and none of the runner's other settings,
  # which the phone's app does not see either.
  def self.reference_environment(work, locale, ruby, env = ENV.to_h)
    { "PATH" => [File.dirname(ruby), env.fetch("PATH")].join(File::PATH_SEPARATOR), "HOME" => File.join(work, "home"), "LANG" => locale }
  end

  # The differences between the phone's +report+ and the +reference+
  # Ruby's on +platform+, both normalized with +work+, ENV and a child's
  # taken from +environment+, the one the phone gave the app
  # (Environment), in place of the reference's. On Android that
  # environment's PATH has the app's Ruby's bin folder first, where the
  # runtime puts it as a developer's shell has the Ruby they run.
  def self.differences(reference, report, environment, platform:, work:)
    paths = report.fetch("paths")
    if Parity::ANDROID.include?(platform)
      environment = environment.merge("PATH" => [File.join(paths.fetch("prefix"), "bin"), environment["PATH"]].compact.join(":"))
    end
    given = Parity::Reports.normalize({ "paths" => paths, "ENV" => environment }, work:).fetch("ENV")
    skipped = Parity::IOS.include?(platform) ? NOT_YET : []
    expected = Parity::Reports.normalize(reference, work:).merge("ENV" => given, "child ENV" => given).except(*skipped)
    Parity::Reports.compare(expected, Parity::Reports.normalize(report, work:).except(*skipped), platform:)
  end

  # Facts of the probe's that iOS does not yet compare. "gem commands"
  # runs ruby and a gem's command by name, which iOS lets no app do.
  NOT_YET = ["gem commands"].freeze

  # +runtimes+ is the folder that holds this computer's desktop runtime,
  # whose Ruby is the reference where the runtime build compiled it
  # (Parity#unpack_reference), or nil for the one Parity looks in.
  def initialize(target:, work: File.join(ROOT, "tmp", "mobile-parity"), out: $stdout, runtimes: nil)
    @target = target
    @work = File.expand_path(work)
    @out = out
    @runtimes = runtimes
  end

  # Compares the probe's +report+ from the phone with the reference
  # Ruby's, for the device named +device+, prints and records the
  # differences, and returns whether every one is justified. Its ENV,
  # and a child's, are compared with +environment+, the one the phone
  # gave the app (Environment), not with the desktop's.
  def compare(report, device, environment:)
    differences = MobileParity.differences(reference_report, report, environment, platform: @target, work: @work)
    lines = [
      "Parity on #{@target} (#{device}) with ruby main.rb on #{desktop}, and with the environment the phone gave the app: " \
        "#{differences.count(&:justified?)} justified, " \
        "#{differences.count { |difference| !difference.justified? }} unjustified differences",
      *differences.map(&:to_s),
    ]
    @out.puts lines
    summary = ENV.fetch("GITHUB_STEP_SUMMARY", nil)
    File.write(summary, "```\n#{lines.join("\n")}\n```\n", mode: "a") if summary
    differences.all?(&:justified?)
  end

  # The differences between a phone's +report+ of +app+'s facts, which
  # hold no path, and the same app's under bundle exec ruby main.rb on
  # this computer, printed and recorded as compare does, and whether
  # every one is justified.
  def compare_facts(app, report, device)
    differences = Parity::Reports.compare(reference_facts(app), report, platform: @target, check: :facts)
    lines = [
      "#{app.name} on #{@target} (#{device}) with bundle exec ruby main.rb on #{desktop}: " \
        "#{differences.count(&:justified?)} justified, " \
        "#{differences.count { |difference| !difference.justified? }} unjustified differences",
      *differences.map(&:to_s),
    ]
    @out.puts lines
    summary = ENV.fetch("GITHUB_STEP_SUMMARY", nil)
    File.write(summary, "```\n#{lines.join("\n")}\n```\n", mode: "a") if summary
    differences.all?(&:justified?)
  end

  # Checks what +app+ logged on the device named +device+, a Logged:
  # that it exited with status 0 and printed its line, or that an app
  # that stays open printed its line and has not ended, or, for the parity
  # probe, that every difference its report shows, read from its standard
  # output alone, from ruby main.rb's and from the environment its host
  # logged, is justified. A failure reports both streams. Returns
  # whether it passed.
  def check(app, logged, device)
    entries = logged.entries
    status = MobileParity.status(entries)
    if app.stays_open
      raise "#{app.name} on #{device} ended, with status #{status}:\n#{entries.last(40).join("\n")}" if status
    elsif !status&.zero?
      raise "#{app.name} on #{device} exited with status #{status}:\n#{entries.last(40).join("\n")}"
    end
    return compare_facts(app, MobileParity.report(logged.output), device) if app.facts
    return compare(MobileParity.report(logged.output), device, environment: Environment.read(entries)) unless app.prints

    line = entries.find { |entry| entry.match?(app.prints) }
    raise "#{app.name} on #{device} printed no line matching #{app.prints.source}:\n#{entries.join("\n")}" unless line

    Array(app.also).each do |also|
      next if entries.any? { |entry| entry.match?(also) }

      raise "#{app.name} on #{device} printed no line matching #{also.inspect}:\n#{entries.map(&:inspect).join("\n")}"
    end

    @out.puts "#{app.name} on #{device}: #{line}"
    true
  end

  # The desktop platform whose Ruby the reference is: the one this
  # computer runs.
  private def desktop
    Fledge::Platform.local
  end

  # +app+'s report under the desktop Ruby of this computer, run as a
  # developer runs a project with gems (Parity#bundle_exec_report), from
  # a copy of its folder, with the reference's environment and a
  # GEM_HOME of the person's.
  private def reference_facts(app)
    (@reference_facts ||= {})[app.path] ||= begin
      folder = File.join(@work, "reference-#{File.basename(app.path)}")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p([File.join(@work, "reference"), File.join(@work, "home"), File.join(@work, "person-gems")])
      FileUtils.cp_r(File.join(ROOT, app.path), folder)
      FileUtils.rm_rf(File.join(folder, ".bundle"))
      parity = Parity.new(platform: desktop, work: @work, **{ runtimes: @runtimes }.compact)
      ruby = parity.reference_ruby
      env = MobileParity.reference_environment(@work, MobileParity.reference_locale(ruby), ruby)
      parity.bundle_exec_report(folder, env.merge("GEM_HOME" => File.join(@work, "person-gems")))
    end
  end

  # The probe's report under the desktop Ruby of this computer that its
  # parity check compares with (Parity#unpack_reference), run as ruby
  # main.rb from a copy of the probe's folder, with no arguments, as the
  # host app passes none.
  private def reference_report
    @reference_report ||= begin
      FileUtils.rm_rf(File.join(@work, "reference"))
      FileUtils.mkdir_p([File.join(@work, "reference"), File.join(@work, "home")])
      ruby = Parity.new(platform: desktop, work: @work, **{ runtimes: @runtimes }.compact).unpack_reference
      app = File.join(@work, "reference-app")
      FileUtils.rm_rf(app)
      FileUtils.cp_r(Parity::PROBE, app)
      out, err, status = Open3.capture3(MobileParity.reference_environment(@work, MobileParity.reference_locale(ruby), ruby), ruby, "main.rb", chdir: app, unsetenv_others: true)
      raise "ruby main.rb failed (#{status}):\n#{out}\n#{err}" unless status.success?

      Parity::Reports.report(out)
    end
  end
end

require_relative "mobile_parity/https"
require_relative "mobile_parity/ios"
require_relative "mobile_parity/android"

if $PROGRAM_NAME == __FILE__
  command, path = ARGV
  passed = case command
  when "ios" then MobileParity::IOS.new(runtimes: path).call
  when "android-build" then MobileParity::Android.build(runtimes: path)
  when "android" then MobileParity::Android.new.call
  when "android-check" then MobileParity::Android.check(path, $stdout) || true
  when "android-bundle"
    work = File.join(MobileParity::ROOT, "tmp", "mobile-parity", "android", "bundle")
    MobileParity::Android.check_bundle(path, apks: File.join(work, "app.apks"), work:, out: $stdout) || true
  else abort "usage: ruby tasks/mobile_parity.rb ios RUNTIMES_DIR | android-build RUNTIMES_DIR | android | android-check APK | android-bundle AAB"
  end
  exit(passed ? 0 : 1)
end
