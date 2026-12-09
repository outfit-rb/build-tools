# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "stringio"
require "yaml"
require_relative "runtime_builder"
require_relative "../lib/fledge/cli"
require_relative "parity/difference"
require_relative "parity/justification"
require_relative "parity/reports"
require_relative "parity/mobile"
require_relative "parity/windowed"

# The parity check: an app's Ruby code must see the
# same Ruby under Fledge as it does run as its developer runs it.
#
# It builds the probe app in test/fixtures/parity with fledge build, from
# this computer's runtime, runs it, then runs the same main.rb with the
# very Ruby the runtime was made from (its own bin/ruby, unpacked from
# the runtime's archive, without Fledge's RubyGems defaults), as
# ruby main.rb from the app's folder. Then it does the same for a
# gem-shaped app: test/fixtures/my_cool_app (on ARM64 Windows, where CI
# builds it no native gem, the same app without one) with the probe as
# its exe/my_cool_app, built with its locked gems, against bundle exec ruby
# exe/my_cool_app on the same Ruby, with the bundle installed there as
# its developer would install it (bundle install, into GEM_HOME); and
# again for test/fixtures/bundled_with, whose Gemfile.lock names a
# Bundler no runtime's Ruby ships, which bundle exec runs; and again for
# test/fixtures/time_zones, whose report holds what Time and a gem's zone
# data answer in named zones, against bundle exec ruby main.rb. Each
# pair gets the same arguments and the same environment: the caller's,
# without the caller's own Ruby settings, plus a GEM_HOME, a RUBYOPT, and
# two markers that stand for a person's. It normalizes paths (the app's
# folder, its project's root, each Ruby's prefix, the home folder, the
# work folder), and compares every fact.
#
# Every difference is either listed in JUSTIFIED, with the reason it is
# right, or fails the check. On Windows it runs the script check again
# under code page 437, as a console in the United States starts. On
# macOS and Linux it runs it again with no locale at all, as a desktop
# starts an app, and under LC_ALL=C and LC_CTYPE=C, which a person sets
# on purpose. Then it builds the probe as a windowed app and
# starts it, and ruby main.rb, as each desktop starts an app: through
# Launch Services on macOS, ShellExecuteEx on Windows, and GLib's gio
# launch of a desktop entry on Linux (Parity::Windowed).
#
# Run it as rake parity, after rake runtime or with FLEDGE_RUNTIME_DIR set.
class Parity
  ROOT = File.expand_path("..", __dir__)
  PROBE = File.join(ROOT, "test", "fixtures", "parity")
  # The gem-shaped app whose exe/my_cool_app the probe stands in for.
  GEM_APP = File.join(ROOT, "test", "fixtures", "my_cool_app")
  # Platforms on which the gem-shaped check takes GEM_APP without its
  # native gem, ledger: those whose CI jobs build no my_cool_app
  # (ci.yml's ARM64 Windows leg).
  WITHOUT_LEDGER = %w[aarch64-mingw-ucrt].freeze
  # GEM_APP without ledger, which stands in for it on WITHOUT_LEDGER.
  GEM_APP_WITHOUT_LEDGER = File.join(ROOT, "test", "fixtures", "my_cool_app_without_ledger")
  # The app whose Gemfile.lock names another Bundler than the runtime's,
  # whose exe/bundled_with the probe stands in for.
  BUNDLED_WITH_APP = File.join(ROOT, "test", "fixtures", "bundled_with")
  # The app that reports what Time and a gem's zone data answer in named
  # zones, whose Ruby the check compares as it compares the probe's.
  TIME_ZONES = File.join(ROOT, "test", "fixtures", "time_zones")
  ARGUMENTS = ["one", "two words", "ünïcödé"].freeze

  # Where bundle install puts a gem's files for the person, and where
  # fledge build puts them in the app.
  PERSON_GEMS = %r{<work>/person-gems}
  APP_GEMS = %r{<prefix>/lib/ruby/gems/#{ABI}}o

  # The variables Bundler sets for the bundle it set up, whose values
  # name where the gems are.
  BUNDLE_LOCATIONS = /\A"(?<name>GEM_HOME|PATH)"=/

  # PATH, as Windows itself spells it.
  SPELLED_LOCATIONS = /\A"(?<name>Path)"=/

  # The variables bundle exec sets that name where its Bundler is, when
  # that is a gem bundle install installed for the person, or fledge
  # build for the app: its bundle program, its bundler/setup, and its lib
  # folder (Bundler::SharedHelpers#set_bundle_variables, #set_rubyopt, and
  # #set_rubylib, at Bundler 4.0.20).
  BUNDLER_VARIABLES = /\A"(?<name>BUNDLE_BIN_PATH|BUNDLER_SETUP|RUBYLIB|RUBYOPT)"="(?<before>[^"]*)/

  # The facts a C locale decides: the character set Ruby reads text,
  # paths, and arguments in.
  LOCALE_FACTS = ["Encoding.default_external", "Encoding.find('locale')", "Encoding.find('filesystem')"].freeze

  # What the gem commands' "ruby" child says and how it ended, as the
  # runtime's ruby.exe answers, or as the child does that ended with
  # Windows' Ctrl-C exit before it printed anything.
  WINDOWED_CHILD_RUBY = [
    %r{\A"ruby"=\["<prefix>/bin/ruby\.exe",true\]\z},
    /\A"ruby's status"=\{"to_i":0,"exitstatus":0,"termsig":null,"inspect":"#<Process::Status: exit 0>"\}\z/,
    /\A"ruby"=\["",null\]\z/,
    /\A"ruby's status"=\{"to_i":80386,"exitstatus":null,"termsig":2,"inspect":"#<Process::Status: SIGINT \(signal 2\)>"\}\z/,
  ].freeze

  JUSTIFIED = [
    *%w[$0 __FILE__ $PROGRAM_NAME].map do |fact|
      Justification.new(fact:, reference: [/\A"main\.rb"\z/], app: [%r{\A"<app>/main\.rb"\z}], checks: %i[script],
        reason: "ruby main.rb names the script as typed. The launcher runs it by its absolute path, as " \
          "ruby /path/to/app/main.rb would, since a person may start the app from any folder.")
    end,
    *%w[$0 __FILE__ $PROGRAM_NAME].map do |fact|
      Justification.new(fact:, reference: [%r{\A"exe/(?:my_cool_app|bundled_with)"\z}], app: [%r{\A"<app>/(?:my_cool_app|bundled_with)"\z}],
        checks: %i[bundle],
        reason: "bundle exec ruby exe/my_cool_app names the program as typed. The launcher runs it by its absolute " \
          "path, since a person may start the app from any folder.")
    end,
    Justification.new(fact: "$LOAD_PATH", reference: [%r{\A"#{PERSON_GEMS}/(?<gem>(?:gems|extensions)/.*)\z}],
      app: [%r{\A"#{APP_GEMS}/(?<gem>(?:gems|extensions)/.*)\z}], checks: %i[bundle],
      reason: "bundle install put the gems in the person's GEM_HOME; fledge build put the same gems in the runtime's gem " \
        "folder, beside Ruby's own. " \
        "Bundler sets up the same gems, in the same order, from each, and a gem compiled as it installs, as ledger " \
        "is on a Ruby its prebuilt gems do not support, adds its extensions folder from each."),
    Justification.new(fact: "$LOADED_FEATURES", reference: [%r{\A"#{PERSON_GEMS}/gems/(?<file>bundler-(?!.*/bundler/feature_flag\.rb"\z).*)\z}],
      app: [%r{\A"#{APP_GEMS}/gems/(?<file>bundler-.*)\z}],
      checks: %i[bundle],
      reason: "bundle exec runs the Bundler the lockfile names, which bundle install put in the person's GEM_HOME; " \
        "fledge build put the same Bundler in the runtime's gem folder, and the app runs it. The same files " \
        "load, in the same order, from each."),
    *["ENV", "child ENV"].map do |fact|
      Justification.new(fact:, reference: [%r{#{BUNDLER_VARIABLES}#{PERSON_GEMS}/gems/(?<after>bundler-.*)\z}],
        app: [%r{#{BUNDLER_VARIABLES}#{APP_GEMS}/gems/(?<after>bundler-.*)\z}], checks: %i[bundle],
        reason: "bundle exec names the Bundler it runs in BUNDLE_BIN_PATH, BUNDLER_SETUP, RUBYLIB, and RUBYOPT: the " \
          "lockfile's, in the person's GEM_HOME on their computer and in the runtime's gem folder in the app. " \
          "The rest of each value is the same in both.")
    end,
    *["ENV", "child ENV"].map do |fact|
      Justification.new(fact:, reference: [BUNDLE_LOCATIONS], app: [BUNDLE_LOCATIONS], checks: %i[bundle],
        reason: "Bundler points GEM_HOME and PATH at the bundle's gems, as bundle exec does: the person's GEM_HOME on " \
          "their computer, the runtime's gem folder in the app. Everything else Bundler sets, it sets over the " \
          "person's own values in both, and records theirs as BUNDLER_ORIG_*.")
    end,
    *["ENV", "child ENV", "Bundler.original_env", "Bundler.unbundled_env", "original child ENV", "unbundled child ENV"].map do |fact|
      Justification.new(fact:, reference: [SPELLED_LOCATIONS], app: [SPELLED_LOCATIONS], platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt],
        checks: %i[spelled],
        reason: "As for GEM_HOME and PATH: Bundler puts the bundle's gems first in PATH, which Windows spells Path, the " \
          "person's GEM_HOME on their computer and the runtime's gem folder in the app. Bundler's EnvironmentPreserver " \
          "looks PATH up by its own spelling, so under bundle exec, as in the app, Bundler.original_env keeps that Path " \
          "rather than the person's.")
    end,
    *["ENV", "child ENV"].map do |fact|
      Justification.new(fact:, reference: [/\A"bundle_gemfile"=(?<gemfile>.*)\z/], app: [/\A"BUNDLE_GEMFILE"=(?<gemfile>.*)\z/],
        platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt], checks: %i[spelled],
        reason: "The same Gemfile, spelled as Bundler spells it. bundle exec keeps the person's spelling, bundle_gemfile, " \
          "since Ruby's ENV writes keep a variable's name. But Bundler's settings read ENV by Bundler's spelling alone " \
          "(bundler/settings.rb, Settings#initialize), and Bundler.setup takes the Gemfile from them (bundler.rb, " \
          "configure_custom_gemfile), so with the person's spelling a Ruby the app starts with bundler/setup sets up " \
          "the Gemfile the person's own .bundle/config names.")
    end,
    *["Bundler.original_env", "Bundler.unbundled_env", "original child ENV", "unbundled child ENV"].map do |fact|
      Justification.new(fact:, reference: [/\A"bundle_gemfile"=/], platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt],
        checks: %i[spelled],
        reason: "bundle exec's Bundler.original_env takes bundle_gemfile, and the Gemfile ENV names, from ENV under the " \
          "person's spelling (bundler/environment_preserver.rb, restore), and Bundler.unbundled_env keeps it, since it " \
          "removes BUNDLE_ variables by Bundler's spelling. The app's ENV spells it BUNDLE_GEMFILE, as the difference in " \
          "ENV says why, and a restart inherits only ENV, so the app's Bundler.original_env holds no bundle_gemfile, " \
          "before a restart or after it.")
    end,
    Justification.new(fact: "$VERBOSE", reference: [/\Anull\z/], app: [/\Afalse\z/],
      reason: "The person's RUBYOPT (-W0 here) is hidden from the app's boot, " \
        "so it cannot change how the app runs; it still reaches the app's ENV and every program the app starts."),
    Justification.new(fact: "$LOADED_FEATURES", reference: [%r{\A"(?:<prefix>/lib/ruby/#{ABI}|#{PERSON_GEMS}/gems/bundler-[^/"]+/lib)/bundler/feature_flag\.rb"\z}o],
      checks: %i[bundle],
      reason: "With no setting that says where the bundle's gems are, Bundler asks its feature flags whether to use " \
        "Ruby's own gem folder; the app's settings say so (path.system, as Warbler's does), so it never asks."),
    Justification.new(fact: "Gem.path", reference: [%r{\A"<work>/person-gems"\z}, /\A"<user-gems>"\z/],
      reason: "The app's gems are the runtime's alone: the person's GEM_HOME, GEM_PATH, and " \
        "Gem.user_dir never shadow them, wherever RubyGems puts that (under the home folder, or under " \
        "XDG_DATA_HOME, rubygems/defaults.rb's Gem.user_dir and Gem.data_home). Their ENV still reaches the app and its child processes."),
    Justification.new(fact: "Gem.dir", reference: [%r{\A"<work>/person-gems"\z}], app: [%r{\A"<prefix>/lib/ruby/gems/#{ABI}"\z}o],
      reason: "As for Gem.path: RubyGems installs into the runtime's gem folder, never the person's GEM_HOME."),
    Justification.new(fact: "$LOADED_FEATURES", app: [%r{\A"<prefix>/lib/ruby/#{ABI}/rubygems/defaults/operating_system\.rb"\z}o],
      platforms: ["arm64-darwin", "x86_64-linux", "aarch64-linux", "x86_64-linux-musl", "aarch64-linux-musl", "x64-mingw-ucrt", "aarch64-mingw-ucrt", *MOBILE],
      reason: "Fledge's RubyGems defaults keep RubyGems to the runtime's gems; " \
        "the Ruby a runtime is built from ships no such file."),
    Justification.new(fact: "Windows", platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt],
      reference: [/\A"code page"=\d+\z/, /\A"narrow DLL load"="no DLL"\z/],
      app: [/\A"code page"=65001\z/, /\A"narrow DLL load"="loaded"\z/],
      reason: "The app's program declares UTF-8 as its ANSI code page, where ruby.exe keeps the " \
        "system's, so a gem that hands Ruby's UTF-8 paths to a Windows function that reads them in that code " \
        "page, as ffi opens a DLL with LoadLibraryExA, finds the file under a folder named outside ASCII. The " \
        "runtime's ruby.exe, which RbConfig.ruby names, declares it too, so a child Ruby has its parent's code " \
        "page in the app as under ruby.exe."),
    Justification.new(fact: "Encoding.find('locale')", platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt], checks: %i[windowed],
      reference: [/\A"[\w-]+"\z/], app: [/\A"UTF-8"\z/],
      reason: "The launcher's manifest makes UTF-8 the process's ANSI code page (activeCodePage), so that a gem's " \
        "narrow Windows calls, such as ffi's LoadLibraryExA, read Ruby's UTF-8 paths under a folder named outside " \
        "ASCII. With no console, as a windowed app starts, Ruby " \
        "takes its locale from the ANSI code page (localeinit.c, GetConsoleCP, then GetACP), and a process has one " \
        "ANSI code page, so it cannot have both; RubyInstaller's rubyw.exe keeps the system's, such as Windows-1252. " \
        "The runtime's rubyw.exe declares UTF-8 too (launcher.md, \"bin/ruby and restarts\"). With a console both " \
        "take the console's code page."),
    Justification.new(fact: "$LOADED_FEATURES", platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt], checks: %i[windowed],
      reference: [%r{\A"<prefix>/lib/ruby/#{ABI}/[\w-]+/enc/\w+\.so"\z}o],
      reason: "As for Encoding.find('locale'): Ruby loads the extension of the locale's encoding as it boots, such " \
        "as enc/windows_1252.so, and UTF-8, the app's, is built into Ruby."),
    Justification.new(fact: "gem commands", platforms: %w[x64-mingw-ucrt], checks: %i[windowed],
      reference: WINDOWED_CHILD_RUBY, app: WINDOWED_CHILD_RUBY,
      reason: "Quarantined (issue 272), cause not found: in the windowed check, the child ruby either side starts " \
        "last among its gem commands has ended with Windows' Ctrl-C exit (STATUS_CONTROL_C_EXIT, which Ruby reports " \
        "as SIGINT) and printed nothing, on the reference side or on the app's, in three of four checks of one " \
        "runtime on one computer, and twice before on CI's runners. A child started by IO.popen from rubyw.exe run " \
        "from a shell ended so in none of 80 starts. Only that exit, against the child's usual answer, is allowed."),
    *LOCALE_FACTS.map do |fact|
      Justification.new(fact:, reference: [/\A"US-ASCII"\z/], app: [/\A"UTF-8"\z/], checks: %i[no_locale],
        reason: "With no locale at all (no LC_ALL, LC_CTYPE, or LANG, or LANG=C), as a desktop, a service manager, " \
          "or env -i starts an app, ruby takes the C locale, whose character set is ASCII; the launcher and the " \
          "runtime's bin/ruby take a UTF-8 locale instead, as Python does under PEP 538. launchd gives a " \
          "double-clicked app no locale at all, and Ruby still boots in the C locale, but it gives a folder " \
          "named outside ASCII in the app's path, or the person's home, three encodings, so Bundler's setup " \
          "and the app's own code fail for a person who never meets Ruby. An explicit LC_ALL or LC_CTYPE, C included, is kept as ruby keeps it, and " \
          "nothing is exported: ENV and every program the app starts see the person's own locale.")
    end,
    *MOBILE_JUSTIFIED,
  ].freeze

  attr_reader :platform

  def initialize(platform: Fledge::Platform.local, work: File.join(ROOT, "tmp", "parity"),
    runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime")), out: $stdout
  )
    @platform = platform
    @work = File.expand_path(work)
    @runtimes = runtimes
    @out = out
    @builder = RuntimeBuilder.new(platform:)
  end

  # Runs the check and returns true when every difference is justified.
  def call
    FileUtils.rm_rf(@work)
    FileUtils.mkdir_p(@work)
    @launcher = build_app
    @ruby = unpack_reference
    @reference_app = File.join(@work, "reference-app")
    FileUtils.cp_r(PROBE, @reference_app)
    results = [check("", nil)]
    results << check(" under code page 437", "437") if platform.windows?
    unless platform.windows?
      results << check(" with no locale", nil, locale: {}, check: :no_locale)
      results << check(" under LC_ALL=C", nil, locale: { "LC_ALL" => "C" })
      results << check(" under LC_CTYPE=C", nil, locale: { "LC_CTYPE" => "C" })
    end
    results << check_windowed
    results << check_bundle(Parity.gem_app(platform.name))
    results << check_bundle(BUNDLED_WITH_APP, "bundled_with", "BundledWith", " of an app whose lockfile names another Bundler")
    results << check_time_zones
    results.all?
  end

  # The gem-shaped app on the platform named +platform+: GEM_APP, or
  # GEM_APP_WITHOUT_LEDGER on WITHOUT_LEDGER.
  def self.gem_app(platform)
    WITHOUT_LEDGER.include?(platform) ? GEM_APP_WITHOUT_LEDGER : GEM_APP
  end

  # The gem-shaped check: the probe as the program exe/PROGRAM of
  # +source+ (test/fixtures/my_cool_app's exe/my_cool_app, unless given), built
  # with its locked gems as the app +name+, against bundle exec ruby
  # exe/PROGRAM, with the bundle installed into the person's GEM_HOME by
  # bundle install, which installs the Bundler the lockfile names, as it
  # does for a developer.
  private def check_bundle(source = GEM_APP, program = "my_cool_app", name = "MyCoolApp", label = " of a gem-shaped app with bundle exec")
    env = environment
    project = Parity.gem_probe(File.join(@work, "#{program}-app"), source:, program:)
    reference = Parity.gem_probe(File.join(@work, "reference-#{program}-app"), source:, program:)
    bundle = install_bundle(env, reference)
    launcher = build_app(File.join(project, "exe", program), name)
    expected = run([@ruby, bundle, "exec", @ruby, "exe/#{program}", *ARGUMENTS], reference, developer(env))
    actual = run([launcher, *ARGUMENTS], File.join(File.dirname(launcher), "app"), env)
    differences = Reports.compare(Reports.normalize(expected, work: @work), Reports.normalize(actual, work: @work),
      platform: platform.name, check: :bundle)
    report(label, env, differences)
    return differences.all?(&:justified?) unless platform.windows? && program == "my_cool_app"

    [differences.all?(&:justified?), check_spelled_otherwise(env, [@ruby, bundle, "exec", @ruby, "exe/#{program}"], reference, launcher)].all?
  end

  # Runs bundle install in +reference+ as a developer does, into the
  # person's GEM_HOME, with the lockfile frozen and the Bundler the
  # lockfile names, and returns the bundle program.
  private def install_bundle(env, reference)
    bundle = File.join(File.dirname(@ruby), "bundle")
    install_bundler(env)
    system(developer(env).merge("BUNDLE_FROZEN" => "true"), @ruby, bundle, "install", "--quiet", chdir: reference, unsetenv_others: true, exception: true)
    bundle
  end

  # The time zone check: TIME_ZONES built with its locked gem, against
  # bundle exec ruby main.rb with the gem installed into the person's
  # GEM_HOME. The report holds facts and no path, so nothing is
  # normalized.
  private def check_time_zones
    env = environment
    reference = File.join(@work, "reference-time-zones")
    FileUtils.cp_r(TIME_ZONES, reference)
    launcher = build_app(TIME_ZONES, "TimeZones")
    expected = bundle_exec_report(reference, env)
    actual = run([launcher], File.join(File.dirname(launcher), "app"), env)
    differences = Reports.compare(expected, actual, platform: platform.name, check: :facts)
    report(" of the time zone app with bundle exec", env, differences)
    differences.all?(&:justified?)
  end

  # The report of the project in +reference+, run as a developer runs
  # one with gems: bundle install of its lockfile, then bundle exec ruby
  # main.rb, in +env+, whose GEM_HOME is the person's. The mobile check
  # compares a phone's report with it too.
  def bundle_exec_report(reference, env)
    reference_ruby
    bundle = install_bundle(env, reference)
    run([@ruby, bundle, "exec", @ruby, "main.rb"], reference, developer(env))
  end

  # Installs into the person's GEM_HOME the Bundler every fixture locks,
  # which a developer's bundle install would download from RubyGems.org and
  # install there, from the .gem file Fledge's setup installed it from
  # (Parity.bundler_gem), so the check reaches no server
  # (setdef/Fledge#314). It runs RubyGems' command as Ruby's bin/gem does,
  # since Ruby's own MinGW build installs that command as gem.cmd alone,
  # which only cmd.exe runs.
  private def install_bundler(env)
    system(developer(env), @ruby, "-e", "require 'rubygems/gem_runner'; Gem::GemRunner.new.run(ARGV)",
      "install", "--local", "--no-document", "--quiet", Parity.bundler_gem, unsetenv_others: true, exception: true)
  end

  # The .gem file of the Bundler that runs Fledge's bundle, the one
  # Fledge and every fixture lock (test/fixture_lockfiles_test.rb), in the
  # cache of the gem folder Fledge's setup installed it into.
  def self.bundler_gem
    path = Gem.loaded_specs.fetch("bundler").cache_file
    File.file?(path) ? path : raise("no #{File.basename(path)} where Fledge's setup installed Bundler; run bin/setup")
  end

  # On Windows, whose variable names ignore case, the gem-shaped check
  # again with Bundler's variables spelled as a person may spell them:
  # bundle_gemfile, naming the reference's Gemfile, and Path, as Windows
  # itself spells it. Bundler's EnvironmentPreserver looks its keys up
  # case-sensitively, so bundle exec keeps both in ENV as spelled, and
  # Bundler.original_env takes their values from ENV. Then each restarts through
  # RbConfig.ruby, and the app's restart must say what bundle exec's says.
  private def check_spelled_otherwise(env, stock, reference, launcher)
    path = env.keys.find { |name| name.casecmp?("PATH") }
    env = env.except(path).merge("Path" => env.fetch(path), "bundle_gemfile" => File.join(reference, "Gemfile"))
    app = File.join(File.dirname(launcher), "app")
    expected = run([*stock, *ARGUMENTS], reference, developer(env))
    actual = run([launcher, *ARGUMENTS], app, env)
    differences = Reports.compare(Reports.normalize(expected, work: @work), Reports.normalize(actual, work: @work),
      platform: platform.name, check: :spelled)
    label = " of a gem-shaped app with bundle exec, with bundle_gemfile and Path so spelled"
    report(label, env, differences)
    restarts = [[[*stock, "restart"], reference, developer(env)], [[launcher, "restart"], app, env]].map do |command, chdir, given|
      Open3.capture3(given, *command, chdir:, unsetenv_others: true).then { |out, err, status| [out, err, status.exitstatus] }
    end
    @out.puts "Restart#{label}: bundle exec's #{restarts[0].inspect}, the app's #{restarts[1].inspect}"
    differences.all?(&:justified?) && restarts[0] == ["restarted as itself\n", "", 0] && restarts[1] == restarts[0]
  end

  # Writes the gem-shaped probe into the new folder +project+: a copy of
  # +source+ (test/fixtures/my_cool_app, unless given), without the
  # developer's .bundle, with the probe as its exe/PROGRAM, and with
  # +name+, when given, as the app's name in its fledge.kdl. Returns
  # +project+. installed.yml's delivery builds one, and test/integration/built_app_test.rb for
  # the built app's tests.
  def self.gem_probe(project, name: nil, source: GEM_APP, program: "my_cool_app")
    FileUtils.cp_r(source, project)
    FileUtils.rm_rf(File.join(project, ".bundle"))
    FileUtils.cp(File.join(PROBE, "main.rb"), File.join(project, "exe", program))
    File.write(File.join(project, "fledge.kdl"), "name #{name.inspect}\n") if name
    project
  end

  # Runs both, on Windows under +code_page+ when it is given, and with
  # +locale+, when it is given, in place of the caller's locale variables
  # (LANG and LC_*), reports the differences, and returns whether all are
  # justified for +check+.
  private def check(label, code_page, locale: nil, check: :script)
    env = environment(locale)
    reference, app = with_code_page(code_page) do
      [run([@ruby, "main.rb", *ARGUMENTS], @reference_app, developer(env)), run([@launcher, *ARGUMENTS], File.join(File.dirname(@launcher), "app"), env)]
    end
    differences = Reports.compare(Reports.normalize(reference, work: @work), Reports.normalize(app, work: @work), platform: platform.name,
      check:)
    report(label, env, differences)
    differences.all?(&:justified?)
  end

  # The windowed check (Parity::Windowed): the probe as a windowed app
  # against ruby main.rb, each started as the desktop starts an app, in
  # the caller's environment as for the script check.
  private def check_windowed
    env = environment
    reference, app = Windowed.new(self, ruby: @ruby, script: File.join(@reference_app, "main.rb"), work: @work).reports(env)
    differences = Reports.compare(Reports.normalize(reference, work: @work), Reports.normalize(app, work: @work), platform: platform.name,
      check: :windowed)
    report(" of a windowed app, started as the desktop starts one", env, differences)
    differences.all?(&:justified?)
  end

  # Runs the block with the console's code page set to +code_page+, as
  # chcp sets it for a person, and then puts the old one back. Programs
  # this process starts share its console, and Ruby on Windows takes
  # Encoding.default_external from the console's code page.
  private def with_code_page(code_page)
    return yield unless code_page

    original = `chcp.com`[/\d+/] or raise "chcp printed no code page"
    system("chcp.com", code_page, out: File::NULL, exception: true)
    begin
      yield
    ensure
      system("chcp.com", original, out: File::NULL, exception: true)
    end
  end

  private def report(label, env, differences)
    lines = [
      "Parity on #{platform}#{label}: #{differences.count(&:justified?)} justified, " \
        "#{differences.count { |difference| !difference.justified? }} unjustified differences",
      "Both ran with the caller's #{env.size - PERSON.size - 1} variables, less their Ruby settings, " \
        "an empty HOME, and #{PERSON.join(', ')}",
      *differences.map(&:to_s),
    ]
    @out.puts lines
    summary = ENV.fetch("GITHUB_STEP_SUMMARY", nil)
    File.write(summary, "```\n#{lines.join("\n")}\n```\n", mode: "a") if summary
  end

  # Settings that stand for a person's own Ruby: an empty GEM_HOME, a
  # RUBYOPT that only quiets warnings, and RUBY_ and BUNDLE_ variables no
  # Ruby reads.
  PERSON = %w[GEM_HOME RUBYOPT RUBY_PARITY_PERSON BUNDLE_PARITY_PERSON].freeze

  # The caller's environment without their own Ruby settings (as for a
  # person who has none), with an empty home folder, so the caller's own
  # gems stay out of both runs, plus PERSON. With +locale+, the caller's
  # LANG and LC_* variables give way to it: {} stands for an app a
  # desktop starts, with no locale at all.
  private def environment(locale = nil)
    clean = ENV.to_h.reject { |name, _| name.upcase.start_with?("RUBY", "GEM_", "GEMRC", "BUNDLE_", "BUNDLER_") }
    clean = clean.reject { |name, _| name == "LANG" || name.start_with?("LC_") }.merge(locale) if locale
    home = File.join(@work, "home")
    person_gems = File.join(@work, "person-gems")
    FileUtils.mkdir_p([home, person_gems])
    clean.merge("HOME" => home, PERSON[0] => person_gems, PERSON[1] => "-W0", PERSON[2] => "1", PERSON[3] => "1")
  end

  # +env+ as a developer's shell hands it to the Ruby they run: with that
  # Ruby's bin folder first on PATH, where the shell found ruby and
  # bundle, as a version manager or RubyInstaller's installer puts it, and
  # where gem install writes the gems' commands. A command bundle install
  # writes runs the ruby PATH finds (Gem::Installer#bash_prolog_script and
  # #windows_stub_script), so without it the reference's would run
  # whatever Ruby the caller has.
  def developer(env)
    name = env.keys.find { |key| key.casecmp?("PATH") } || "PATH"
    env.merge(name => [File.dirname(@ruby), env[name]].compact.join(File::PATH_SEPARATOR))
  end

  private def run(command, chdir, env)
    out, err, status = Open3.capture3(env, *command, chdir:, unsetenv_others: true)
    raise "#{command.join(' ')} failed (#{status}):\n#{out}\n#{err}" unless status.success?

    Reports.report(out)
  end

  # Builds +path+ (default: the probe) with fledge build into the work
  # folder, which must exist, and returns its launcher, the program
  # +name+. The ruby/spec comparison (tasks/ruby_spec.rb) builds its app
  # with it too.
  # The runtime is one this checkout built, which no release lists,
  # so the build is told so (FLEDGE_RUNTIME_DIR_UNCHECKED) and says it
  # is unchecked.
  def build_app(path = PROBE, name = "Parity")
    out = StringIO.new
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1")
    status = Fledge::CLI::Build.new(out:, err:, env:).call(["-o", File.join(@work, "dist"), path])
    raise "fledge build failed: #{err.string}" unless status.zero?

    File.join(@work, "dist", "#{name}-#{platform}", platform.executable(name))
  end

  # Unpacks the Ruby the runtime came from into the work folder, which
  # must exist, as it ships, and returns its ruby program: the runtime
  # itself, whose bin/ruby (on Windows ruby\bin\ruby.exe) is Ruby's own
  # main.c linked against the same libruby or Ruby DLL, without Fledge's
  # RubyGems defaults, which are Fledge's, not the Ruby's it built.
  # Against that reference parity checks what Fledge adds, the launcher
  # and Bundler's setup, and not the Ruby, which is the same on both
  # sides; on Windows it stays so until the reference is ruby-lang.org's
  # own Windows Ruby. The ruby/spec comparison runs its stock Ruby with it.
  def unpack_reference
    archive = File.join(@runtimes, Fledge::Runtimes.file_name(platform))
    into = File.join(@work, "reference")
    FileUtils.mkdir_p(into)
    # tar reads the archive from its own folder, since the GNU tar that
    # Git and MSYS2 put on Windows' PATH reads C: in an archive's path
    # as the name of a remote host.
    system("tar", "-xzf", File.basename(archive), "-C", File.expand_path(into), chdir: File.dirname(archive), exception: true)
    FileUtils.rm_f(Dir.glob(File.join(into, "**", "rubygems", "defaults", "operating_system.rb")))
    rubies = Dir.glob(File.join(into, "**", "bin", platform.executable("ruby")))
    raise "#{archive} holds no single ruby: #{rubies}" unless rubies.size == 1

    rubies.first.to_s
  end

  # The reference Ruby's program: the one #unpack_reference found, or
  # that, unpacked now, for a Parity that no check has run.
  def reference_ruby = @ruby ||= unpack_reference
end

if $PROGRAM_NAME == __FILE__
  platform = ARGV.first ? Fledge::Platform.find(ARGV.first) : Fledge::Platform.local
  exit Parity.new(platform:).call
end
