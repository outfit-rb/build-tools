# frozen_string_literal: true

class Parity
  # The mobile targets, on which the mobile parity check
  # (tasks/mobile_parity.rb) runs the probe.
  MOBILE = RuntimeBuilder::Mobile::PLATFORMS.values.flat_map(&:targets).map(&:name).freeze

  # The iOS targets, whose sandbox lets an app start no program.
  IOS = RuntimeBuilder::Mobile::PLATFORMS.fetch("ios").targets.map(&:name).freeze

  # The Android targets, whose runtime has a ruby program.
  ANDROID = RuntimeBuilder::Mobile::PLATFORMS.fetch("android").targets.map(&:name).freeze

  # The folders of a Ruby's platform-specific files, named for its
  # platform, on the desktops the reference runs on and on the phones.
  DESKTOP_ARCH = "(?:arm64-darwin\\d+|x86_64-linux|aarch64-linux)"
  MOBILE_ARCH = "(?:arm64-darwin|x86_64-linux-android|aarch64-linux-android)"

  # What starting a program raises on iOS: ENOENT in the Simulator,
  # where the program RbConfig.ruby names is missing, and EPERM on a
  # device, where iOS refuses to start any.
  ERRNO_SPAWN = /\A"Errno::(?:ENOENT|EPERM): /

  # The Ruby the phones build, a snapshot of Ruby's master
  # (runtime/sources.yml, mobile.ruby-ios and mobile.ruby-android), and
  # the Ruby of the desktop reference, 4.1.0-preview1 (ruby-build.ruby,
  # ruby.platforms): two points in
  # Ruby's source, whose versions, ABI folders, and bundled and default
  # gems' versions differ.
  PREVIEW_ABI = '4\.1\.0\+5'
  MASTER_ABI = '4\.1\.0\+\d+'

  # The differences between those two Rubies, for the time being: they
  # last only while the phones build Ruby's master and the desktop
  # reference is still 4.1.0-preview1, and go when the macOS
  # and glibc Linux runtimes build from the same source pin
  # (ruby-build.ruby). Each pairs what it allows by everything but the
  # version, so a folder or a gem that one Ruby lacks is still a
  # difference. Each holds only while the two Rubies' revisions differ
  # (Justification#across_revisions): while a phone's pin and its
  # desktop's share a source, none applies, and a phone whose gems'
  # versions differ from its desktop's is a difference.
  MASTER_AGAINST_PREVIEW = [
    Justification.new(fact: "RUBY_DESCRIPTION",
      reference: [/\A"ruby 4\.1\.0preview1 \(2026-10-11 master 2d08b5f42f\) (?<features>[^\[]*)\[#{DESKTOP_ARCH}\]"\z/o],
      app: [/\A"ruby 4\.1\.0dev \(\d{4}-\d\d-\d\d master \h+\) (?<features>[^\[]*)\[#{MOBILE_ARCH}\]"\z/o], platforms: MOBILE, across_revisions: true,
      reason: "Temporary, until the macOS and glibc Linux runtimes build Ruby from the same source as the phones: " \
        "the phones build a snapshot of Ruby's master, and the desktop reference is 4.1.0-preview1, two " \
        "points in Ruby's source. Their version, date, and revision differ; the features and platform are still " \
        "compared."),
    Justification.new(fact: "$LOAD_PATH",
      reference: [%r{\A"<prefix>/lib/ruby/(?<kind>site_ruby/|vendor_ruby/|)#{PREVIEW_ABI}(?<arch>/?)(?:(?<=/)#{DESKTOP_ARCH})?"\z}o],
      app: [%r{\A"<prefix>/lib/ruby/(?<kind>site_ruby/|vendor_ruby/|)#{MASTER_ABI}(?<arch>/?)(?:(?<=/)#{MOBILE_ARCH})?"\z}o], platforms: MOBILE, across_revisions: true,
      reason: "As for RUBY_DESCRIPTION: the two Rubies name their folders for their ABI versions, 4.1.0+5 for the " \
        "preview and a later one for master, in the same places and order."),
    Justification.new(fact: "$LOADED_FEATURES",
      reference: [%r{\A"<prefix>/lib/ruby/#{PREVIEW_ABI}/(?:#{DESKTOP_ARCH}/)?(?<file>[^"]+?)(?:\.(?:so|bundle))?"\z}o],
      app: [%r{\A"<prefix>/lib/ruby/#{MASTER_ABI}/(?:#{MOBILE_ARCH}/)?(?<file>[^"]+?)(?:\.(?:so|bundle))?"\z}o], platforms: MOBILE, across_revisions: true,
      reason: "As for $LOAD_PATH: the same files, from the folders of each Ruby's ABI version."),
    *["Gem.path", "Gem.dir"].map do |fact|
      Justification.new(fact:, reference: [%r{\A"<prefix>/lib/ruby/gems/#{PREVIEW_ABI}"\z}o],
        app: [%r{\A"<prefix>/lib/ruby/gems/#{MASTER_ABI}"\z}o], platforms: MOBILE, across_revisions: true,
        reason: "As for $LOAD_PATH: each Ruby's gem folder is named for its ABI version.")
    end,
    Justification.new(fact: "gems", reference: [/\A"(?<gem>[^" ]+) [^" ]+(?<default>(?: \(default\))?)"\z/],
      app: [/\A"(?<gem>[^" ]+) [^" ]+(?<default>(?: \(default\))?)"\z/], platforms: MOBILE, across_revisions: true,
      reason: "As for RUBY_DESCRIPTION: the two points in Ruby's source hold different versions of the same bundled " \
        "and default gems, as Ruby's master moved them on from 4.1.0-preview1. A gem that one Ruby has and the other " \
        "lacks, or that is a default gem in one and not the other, is still a difference."),
    Justification.new(fact: "requireable", reference: [/\A"(?<gem>io-console|strscan)"="loads, but not its gem"\z/],
      app: [/\A"(?<gem>io-console|strscan)"="loads"\z/], platforms: MOBILE, across_revisions: true,
      reason: "As for RUBY_DESCRIPTION: Ruby's master installs a default gem's specification with the extension it " \
        "collects listed under lib/, as lib/io/console.bundle (ruby/ruby 2cdfc0d20e, [Bug #22420]), so RubyGems maps " \
        "require \"io/console\" and require \"strscan\" to their gems and activates them. 4.1.0-preview1 lists " \
        "io/console.bundle, which RubyGems' register_default_spec skips in a specification whose other files are " \
        "under lib/, so the same requires leave the gems inactive."),
  ].freeze

  # What dlopen says it tried when it finds no library: each path it
  # tried, quoted, with why it failed, separated by commas.
  DLOPEN_TRIED = %q{'[^']*' \([^)]*\)(?:, '[^']*' \([^)]*\))*}

  # Requiring win32-registry, which opens kernel32.dll as it loads.
  WIN32_REGISTRY = /\A"(?<gem>win32-registry)"="Fiddle::DLError: dlopen\(kernel32\.dll, 0x0009\): tried: #{DLOPEN_TRIED}"\z/

  # Each way an app's Ruby on iOS or
  # Android differs from ruby main.rb on the desktop that runs its simulator,
  # and why each is right.
  MOBILE_JUSTIFIED = [
    *MASTER_AGAINST_PREVIEW,
    *["ENV", "child ENV"].map do |fact|
      Justification.new(fact:, app: [/\A"HOME"="<home>"\z/], platforms: ANDROID,
        reason: "The check compares a phone app's ENV, and a child's, with the environment the system gave the " \
          "app, which its host logs (MobileParity::Environment): a phone starts an app with an environment of its " \
          "own, and no person's shell. Android gives an app no HOME, so FledgeRuby sets it to the app's files " \
          "folder, as iOS gives every app one, so that Dir.home is a folder the app may write, as every desktop's " \
          "is; a Ruby the app starts, the Android runtime's ruby program, inherits it.")
    end,
    Justification.new(fact: "child ENV", reference: [/\A"[^"]+"=/], app: [ERRNO_SPAWN], platforms: IOS,
      reason: "An app on iOS starts no programs, since iOS lets no app run one, so the iOS runtime has no Ruby " \
        "program to start, and spawning RbConfig.ruby fails as it does where Ruby is missing (ENOENT in the " \
        "Simulator) or as iOS refuses it (EPERM on a device), and the child sees none of the environment."),
    Justification.new(fact: "RbConfig.ruby is a program", reference: [/\Atrue\z/], app: [/\Afalse\z/], platforms: IOS,
      reason: "As for child ENV: the iOS runtime is a library inside the app, with no bin/ruby, since nothing on " \
        "iOS could run it; RbConfig.ruby names where it would be."),
    Justification.new(fact: "RbConfig.ruby runs", reference: [/\A"42"\z/], app: [ERRNO_SPAWN], platforms: IOS,
      reason: "As for child ENV."),
    Justification.new(fact: "requireable", reference: [WIN32_REGISTRY], app: [WIN32_REGISTRY], platforms: IOS,
      reason: "Requiring win32-registry, a bundled gem that only Windows can load, raises the same Fiddle::DLError " \
        "on iOS as on the Mac, since neither has kernel32.dll. dlopen's message lists the paths it tried, which are " \
        "the Mac's own folders under ruby main.rb, and the Simulator's and the app's in the app."),
    Justification.new(fact: "RUBY_PLATFORM", reference: [/\A"#{DESKTOP_ARCH}"\z/o], app: [/\A"#{MOBILE_ARCH}"\z/o], platforms: MOBILE,
      reason: "Ruby names the platform it was built for: a desktop's for the macOS it was built on (darwin25 for macOS 26) or glibc Linux, a " \
        "phone's for iOS, which Ruby calls arm64-darwin, or Android, which it calls ARCH-linux-android. Fledge " \
        "names its targets for them."),
    Justification.new(fact: "RUBY_DESCRIPTION", reference: [/\A(?<version>"[^"]*) \[#{DESKTOP_ARCH}\]"\z/o],
      app: [/\A(?<version>"[^"]*) \[#{MOBILE_ARCH}\]"\z/o],
      platforms: MOBILE, reason: "As for RUBY_PLATFORM, which it ends with; the version, date, and revision are the same."),
    Justification.new(fact: "$LOAD_PATH", reference: [%r{\A"<prefix>/lib/ruby/(?<folder>(?:site_ruby/|vendor_ruby/)?#{ABI})/#{DESKTOP_ARCH}"\z}o],
      app: [%r{\A"<prefix>/lib/ruby/(?<folder>(?:site_ruby/|vendor_ruby/)?#{ABI})/#{MOBILE_ARCH}"\z}o], platforms: MOBILE,
      reason: "As for RUBY_PLATFORM: Ruby's folders of platform-specific files are named for its platform, in the " \
        "same places and order."),
    Justification.new(fact: "$LOADED_FEATURES",
      reference: [%r{\A"<prefix>/lib/ruby/(?<abi>#{ABI})/#{DESKTOP_ARCH}/(?<file>rbconfig\.rb|[^"]+(?=\.(?:so|bundle)"))(?:\.(?:so|bundle))?"\z}o],
      app: [%r{\A"<prefix>/lib/ruby/(?<abi>#{ABI})/#{MOBILE_ARCH}/(?<file>rbconfig\.rb|[^"]+(?=\.(?:so|bundle)"))(?:\.(?:so|bundle))?"\z}o], platforms: MOBILE,
      reason: "As for $LOAD_PATH: rbconfig.rb, and each of Ruby's extensions and encodings, is in the folder of " \
        "Ruby's platform. An extension is a file on both sides, which differ in the suffix each system gives a " \
        "loadable extension (RbConfig::CONFIG[\"DLEXT\"]): .so on Linux and Android, .bundle on macOS, where the " \
        "reference may run. The check pairs the two sides' entries after setting each one's own suffix aside, so " \
        "the rest of the path, folder and name, must be the same; an entry that differs in anything but the " \
        "suffix is still a difference."),
    *%w[YJIT ZJIT].map do |jit|
      Justification.new(fact: "RubyVM::#{jit}.enabled?", reference: [/\Afalse\z/], app: [/\Anull\z/], platforms: IOS,
        reason: "iOS's Ruby is an interpreter only: iOS gives no app memory it may write code into and run, but a " \
          "browser's web content extension (BrowserEngineKit, \"Protecting code compiled just in time\"), so " \
          "RubyVM::#{jit} is not defined, as in any Ruby built without #{jit}. An app that turns #{jit} on only " \
          "where it is defined runs either way. Android's Ruby has YJIT and ZJIT, each off until the app enables " \
          "it, as on a desktop.")
    end,
    Justification.new(fact: "RbConfig::CONFIG's JITs", reference: [/\A"(?<jit>[YZ]JIT)_SUPPORT"="yes"\z/],
      app: [/\A"(?<jit>[YZ]JIT)_SUPPORT"="no"\z/], platforms: IOS,
      reason: "As for RubyVM::YJIT.enabled?: iOS's Ruby is built without either JIT, and RbConfig says so."),
    Justification.new(fact: "RubyVM::ZJIT.enabled?", reference: [/\Anull\z/], app: [/\Afalse\z/], platforms: ANDROID,
      reason: "Not a difference between Fledge and Ruby, but between two builds of Ruby: the reference is " \
        "jdx/ruby, which is built without ZJIT, so RubyVM::ZJIT is not defined there. Android's Ruby is " \
        "Fledge's own build, which has ZJIT compiled in and off until the app enables it, as a standard Ruby " \
        "built with Rust does; an app that enables ZJIT only where it is defined runs either way. ZJIT enabled " \
        "in the app is still a difference."),
    Justification.new(fact: "RbConfig::CONFIG's JITs", reference: [/\A"(?<jit>ZJIT)_SUPPORT"="no"\z/],
      app: [/\A"(?<jit>ZJIT)_SUPPORT"="yes"\z/], platforms: ANDROID,
      reason: "As for RubyVM::ZJIT.enabled? on Android: jdx/ruby is built without ZJIT, and its RbConfig says so."),
    Justification.new(fact: "ENV from require 'openssl'", app: [%r{\A"PORTABLE_RUBY_SSL_CERT_FILE"="<prefix>/libexec/cert\.pem"\z}],
      platforms: MOBILE,
      reason: "Not a difference between Fledge and Ruby, but between two builds of Ruby. The phones' Rubies carry " \
        "rv-ruby's certificate edit, so require \"openssl\" points PORTABLE_RUBY_SSL_CERT_FILE, rv-ruby's name " \
        "for OpenSSL's SSL_CERT_FILE, at the certificates beside the Ruby (RuntimeBuilder::Certificates). " \
        "The desktop's Ruby, the reference, carries jdx/ruby's edit instead (RuntimeBuilder::SystemCertificates), " \
        "which sets no variable and trusts the computer's own " \
        "certificates first, which a phone app cannot read as OpenSSL would, so the phone keeps rv-ruby's way. " \
        "Every other variable is still compared."),
    Justification.new(fact: "$stdout writes through", reference: [/\Afalse\z/], app: [/\Atrue\z/], platforms: MOBILE,
      reason: "A phone has no terminal: an app's standard output is the pipe the embedding API reads into the " \
        "system log, where a developer watches the app run. Ruby writes through to a terminal but buffers a pipe " \
        "until the program ends, so the runtime has $stdout write through as to a terminal, with Ruby's own " \
        "FMODE_TTY, as under ruby main.rb in one, and as Briefcase's iOS host unbuffers Python's streams; " \
        "$stdout.sync and $stdout.tty? stay false, as under ruby main.rb with its output to a pipe."),
  ].freeze
end
