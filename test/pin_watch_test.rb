# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fake_tools"
require_relative "support/loopback_server"
require_relative "support/msys2_databases"
require_relative "../tasks/pin_watch"
require "stringio"

# The watch that finds a pin upstream has released a newer version of,
# against what each upstream answered on 2026-11-22, saved in
# test/fixtures/pin_watch with each answer cut down to what the watch
# reads: the tags and flags of GitHub's releases, and the lines of each
# page that name a version.
class PinWatchTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  ANSWERS = File.join(__dir__, "fixtures/pin_watch")

  # Serves each URL its saved answer, or the body +bodies+ gives it, and
  # counts the requests; and says of every file that its server serves it,
  # but those of +files+, each with whether it does, or the error that
  # keeps the watch from knowing.
  class Answers
    attr_reader :asked, :sought

    def initialize(bodies = {}, files = {})
      @bodies = bodies
      @files = files
      @asked = []
      @sought = []
    end

    def serves?(url)
      @sought << url
      served = @files.fetch(url, true)
      raise served if served.is_a?(Exception)

      served
    end

    def call(url)
      @asked << url
      body = @bodies.fetch(url) { File.binread(File.join(ANSWERS, url.sub(%r{\Ahttps://}, "").gsub(/[^A-Za-z0-9.]+/, "_"))) }
      raise body if body.is_a?(Exception)

      body
    end

    # A Zstandard file's bytes, unpacked: the answers kept for MSYS2's
    # databases are their tars.
    def zstd(url) = call(url)
  end

  # Upstreams of no pin of Outfit's, whose recorded answers keep the
  # watch's reading of GitHub releases and of an RSS page under test.
  LLVM = { "pins" => ["llvm"], "github" => "llvm/llvm-project", "tag" => '\Allvmorg-(?<version>\d+\.\d+\.\d+)\z' }.freeze
  RCEDIT = { "pins" => ["rcedit"], "github" => "electron/rcedit", "tag" => '\Av(?<version>\d+\.\d+\.\d+)\z' }.freeze
  NSIS = {
    "pins" => ["nsis"],
    "page" => "https://sourceforge.net/projects/nsis/rss?path=/NSIS%203",
    "pattern" => '/NSIS%203/(?<version>3\.\d+(?:\.\d+)?)/',
  }.freeze

  # An upstream of no pin of Outfit's, curl's extracts of Mozilla's CA
  # certificates, whose recorded answer keeps the watch's reading of
  # versions that are dates under test.
  CURL = {
    "pins" => ["mobile.ca-certificates"],
    "current" => '\Acacert-(?<version>\d{4}-\d{2}-\d{2})\z',
    "page" => "https://curl.se/docs/caextract.html",
    "pattern" => 'cacert-(?<version>\d{4}-\d{2}-\d{2})\.pem',
  }.freeze

  # An upstream of no pin of Outfit's, the Android Gradle plugin's, whose
  # recorded answers keep the watch's and the move's reading of a Maven
  # repository's metadata, and of a plain value pin, under test.
  AGP = {
    "pins" => ["mobile.agp"],
    "page" => "https://dl.google.com/android/maven2/com/android/tools/build/gradle/maven-metadata.xml",
    "pattern" => "<version>(?<version>[^<]+)</version>",
    "names" => ["Android Gradle plugin", "AGP"],
  }.freeze

  def watch(sources, upstreams)
    PinWatch.new(sources:, upstreams: upstreams.map { |name, entry| PinWatch::Upstream.from(name, entry) }, unwatched: {})
  end

  def entry(name)
    YAML.safe_load_file(File.join(ROOT, "inputs/upstreams.yml")).fetch("watched").fetch(name)
  end

  def finding(sources, name, upstream = entry(name), answers = Answers.new)
    watch(sources, name => upstream).run(answers).first
  end

  # Where Ruby's website keeps the list of releases it is made from.
  RUBY_LIST = "https://raw.githubusercontent.com/ruby/www.ruby-lang.org/master/_data/releases.yml"

  # That list with +versions+, each with the files Ruby publishes of it.
  def ruby_list(*versions)
    versions.map do |version|
      files = %w[zip tar.gz].map { |extension| [extension.delete_prefix("tar."), ruby_file(version, extension)] }
      "- version: #{version}\n  date: 2026-11-02\n  url:\n#{files.map { |key, url| "    #{key}: #{url}\n" }.join}"
    end.join
  end

  def ruby_file(version, extension = "tar.gz") = "https://cache.ruby-lang.org/pub/ruby/#{version[/\A\d+\.\d+/]}/ruby-#{version}.#{extension}"

  # What the watch finds for a pin of Ruby at +pin+, by the list +list+,
  # where the server serves every file but what +files+ says.
  def ruby_finding(pin, list, files = {}, upstream = entry("ruby"), **)
    answers = Answers.new({ RUBY_LIST => list }, files)
    [watch({ "ruby" => { "version" => pin } }, "ruby" => upstream).run(answers, **).first, answers]
  end

  def test_every_component_of_the_pins_is_watched_or_says_why_not
    watch = PinWatch.load(ROOT)
    named = watch.upstreams.flat_map(&:pins) + watch.unwatched.keys

    assert_includes watch.components, "mobile.xcode", "a plain value is a component"
    assert_includes watch.components, "mobile.ndk", "a mapping of components is not one"
    assert_empty watch.unaccounted, "inputs/upstreams.yml names neither where these are released nor why they are not watched"
    assert_empty named - watch.components, "inputs/upstreams.yml names what inputs/sources.yml does not pin"
  end

  # A reason why a pin is held or not watched that cites a document's
  # section sends a person to that section, which has to exist.
  def test_every_section_a_reason_cites_is_in_its_document
    file = YAML.safe_load_file(File.join(ROOT, "inputs/upstreams.yml"))
    reasons = file.fetch("unwatched").values + file.fetch("watched").values.filter_map { |entry| entry["hold"] }
    cited = reasons.flat_map { |reason| reason.scan(/([\w-]+\.md), "([^"]+)"/) }

    refute_empty reasons
    cited.each do |document, section|
      headings = Dir.glob(File.join(ROOT, "docs", "**", document)).flat_map { |path| File.readlines(path).grep(/\A#+ /).map { |line| line.sub(/\A#+ /, "").chomp } }

      assert_includes headings, section, "inputs/upstreams.yml cites #{document}, \"#{section}\""
    end
  end

  # The version inputs/sources.yml pins at +path+. The watch moves it, so
  # a test reads it here rather than writing down today's.
  def pinned(*path)
    YAML.safe_load_file(File.join(ROOT, "inputs/sources.yml")).dig(*path)
  end

  # Rust's stable channel names its newest release, which the watch
  # compares with ruby-build's Rust.
  def test_rust_is_watched_by_its_stable_channel
    rust = finding({ "ruby-build" => { "rust" => { "version" => "1.99.0" } } }, "rust")

    assert_equal [["ruby-build.rust"], :newer, "1.100.1"], [rust.pins, rust.status, rust.newer]
  end

  # A checkout of a calling repository, whose inputs/sources.yml is this
  # repository's with each of +changes+ made to its text.
  def calling(changes = {})
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "inputs"))
      text = changes.reduce(File.read(File.join(ROOT, "inputs/sources.yml"))) { |result, (from, to)| result.gsub(from, to) }
      File.write(File.join(root, "inputs/sources.yml"), text)
      yield root
    end
  end

  # A checkout of a calling repository whose inputs/sources.yml is this
  # repository's without the pins +pins+ names, each a top-level key.
  def calling_without(*pins)
    calling do |root|
      path = File.join(root, "inputs/sources.yml")
      File.write(path, YAML.safe_load_file(path).except(*pins).to_yaml)
      yield root
    end
  end

  # A caller declares what its rubies are built from, so a caller whose
  # pins lack one of the upstreams that build-tools lists, as outfit-rb/builds-dev's
  # lack GMP, builds as it did before the upstream, and the watch of its
  # pins asks that upstream nothing.
  def test_a_calling_repositorys_watch_leaves_an_upstream_whose_pins_it_lacks
    calling_without("gmp", "alpine-packages") do |root|
      watch = PinWatch.load(root, tools: ROOT)
      names = watch.upstreams.map(&:name)

      assert_includes names, "openssl"
      refute_includes names, "gmp"
      assert_empty names.grep(/\Aalpine-packages/), "no package of the Alpine pin to ask about"
      refute_includes watch.run(Answers.new).map(&:status), :error
    end
  end

  # The pins of build-tools' own checkout are the full set, so a missing
  # one is a fault to fix.
  def test_build_tools_own_watch_fails_on_a_pin_it_lacks
    { "gmp" => "gmp", "alpine-packages" => "alpine-packages" }.each do |lacking, upstream|
      calling_without(lacking) do |root|
        FileUtils.cp(File.join(ROOT, "inputs/upstreams.yml"), File.join(root, "inputs"))
        finding = PinWatch.load(root).run(Answers.new).find { |each| each.name == upstream }

        assert_equal [:error, "inputs/sources.yml has no #{lacking}"], [finding.status, finding.error]
      end
    end
  end

  # mise.toml's Rust builds the Android ruby, so a calling repository's
  # pin of Rust follows build-tools' own pin of it, at the release the
  # caller pins, and never passes it: the code builds no other.
  def test_a_calling_repositorys_pin_that_build_tools_own_files_name_follows_build_tools_pin
    own = pinned("ruby-build", "rust", "version")
    calling(own => "1.0.0") do |root|
      answers = Answers.new
      rust = PinWatch.load(root, tools: ROOT).run(answers).find { |finding| finding.name == "rust" }

      assert_equal [:newer, "1.0.0", own], [rust.status, rust.current, rust.newer]
      refute_includes answers.asked, entry("rust").fetch("page"), "the version is build-tools' pin, not the channel's"
    end
    calling do |root|
      rust = PinWatch.load(root, tools: ROOT).run(Answers.new).find { |finding| finding.name == "rust" }

      assert_equal [:current, nil], [rust.status, rust.newer]
    end
  end

  # The Android recipe builds with the NDK of the pins it is given, and no
  # file of build-tools' own names one, so a calling repository's pin of
  # the NDK moves to the newest release Google lists, as any other pin.
  def test_a_calling_repositorys_pin_of_the_ndk_moves_to_the_release_its_upstream_lists
    calling(pinned("mobile", "ndk", "revision") => "30.0.16138531") do |root|
      answers = Answers.new
      ndk = PinWatch.load(root, tools: ROOT).run(answers).find { |finding| finding.name == "ndk" }

      assert_equal [:newer, "30.0.16138531", "30.0.16248370"], [ndk.status, ndk.current, ndk.newer]
      assert_includes answers.asked, entry("ndk").fetch("page"), "the version is Google's listing's, not build-tools' pin"
    end
  end

  # outfit-rb/builds-dev's Ruby comes from the commit of Ruby's master
  # that its record names, so its watch leaves Ruby's pin.
  def test_a_watch_leaves_the_upstreams_it_is_told_to_leave
    calling do |root|
      watch = PinWatch.load(root, tools: ROOT, leave: ["ruby"])

      refute_includes watch.upstreams.map(&:name), "ruby"
      assert_includes watch.upstreams.map(&:name), "openssl"
    end
  end

  # Xcode is chosen by version on GitHub's macos-26 runners, so the
  # watch reads the versions GitHub lists as installed on that image, and
  # takes only one for which the image build downloads an iOS Simulator
  # ruby, which CI's iOS checks boot a device of. The image's toolset
  # has Xcode 26.6 download none.
  def test_xcode_is_watched_by_the_versions_the_runner_image_installs_an_ios_runtime_for
    xcode = finding({ "mobile" => { "xcode" => "26.5" } }, "xcode")

    assert_equal [["mobile.xcode"], :withheld, "26.5", nil], [xcode.pins, xcode.status, xcode.current, xcode.newer]
    assert_equal ["26.6"], xcode.withheld.keys
    assert_equal "toolset-26.json has the image download no iOS Simulator runtime for Xcode 26.6 (install_runtimes: \"none\")", xcode.withheld["26.6"]
    assert_equal({ "26.6" => xcode.withheld["26.6"] }, xcode.to_h["withheld"])
  end

  XCODE_READMES = "https://raw.githubusercontent.com/actions/runner-images/main/images/macos/macos-26-arm64-Readme.md"
  XCODE_TOOLSET = "https://raw.githubusercontent.com/actions/runner-images/main/images/macos/toolsets/toolset-26.json"

  # The watch's Xcode entry, with the Xcode table of the image's readme
  # listing +installed+ (the versions in that table's order) and the
  # toolset's arm64 Xcodes as +toolset+ says, a link for each and its
  # install_runtimes.
  def xcode(current, installed, toolset)
    table = installed.map { |version| "| #{version}  | 17A1 | /Applications/Xcode_#{version}.app | /Applications/Xcode.app |\n" }.join
    body = toolset.is_a?(String) ? toolset : JSON.generate("xcode" => { "arm64" => { "versions" => toolset.map { |link, runtimes| { "link" => link, "install_runtimes" => runtimes } } } })
    finding({ "mobile" => { "xcode" => current } }, "xcode", entry("xcode"), Answers.new(XCODE_READMES => table, XCODE_TOOLSET => body))
  end

  def test_xcode_moves_to_the_newest_version_the_image_installs_an_ios_runtime_for
    found = xcode("26.4.1", %w[26.6 26.5 26.4.1], "26.6" => "default", "26.5" => "default", "26.4.1" => "default")

    assert_equal [:newer, "26.6", {}], [found.status, found.newer, found.withheld]
  end

  def test_xcode_waits_for_the_runtime_of_a_newer_version_and_says_why_it_holds_it_back
    found = xcode("26.4.1", %w[26.6 26.5 26.4.1], "26.6" => "none", "26.5" => "default", "26.4.1" => "default")

    assert_equal [:newer, "26.5", ["26.6"]], [found.status, found.newer, found.withheld.keys]
    assert_match(/\Atoolset-26\.json has the image download no iOS Simulator runtime for Xcode 26\.6 /, found.withheld["26.6"])
  end

  # A version below one the watch takes is no news, as the watch would
  # not take it anyway.
  def test_xcode_names_no_held_back_version_below_one_it_takes
    found = xcode("26.2", %w[26.6 26.5 26.4.1 26.3 26.2], "26.6" => "none", "26.5" => "default", "26.4.1" => "default", "26.3" => "none", "26.2" => "none")

    assert_equal [:newer, "26.5", ["26.6"]], [found.status, found.newer, found.withheld.keys]
  end

  # The image build reads install_runtimes as Install-XcodeAdditionalSimulatorRuntimes
  # does: "default" downloads every platform's rubies, "none" none, and
  # a list those it names, an iOS entry of "skip" downloading none of iOS's.
  def test_xcode_takes_a_version_only_when_its_install_runtimes_download_ios
    ios = [{ "iOS" => ["26.7"] }, { "watchOS" => ["default"] }]
    watch_only = [{ "watchOS" => ["default"] }, { "tvOS" => ["default"] }]
    skipped = [{ "iOS" => ["skip"] }, { "watchOS" => ["default"] }]
    found = -> (runtimes) { xcode("26.5", %w[26.7 26.5], "26.7" => runtimes, "26.5" => "default") }

    assert_equal [:newer, "26.7"], [found.call(ios).status, found.call(ios).newer]
    assert_equal %i[withheld withheld withheld], [found.call(watch_only).status, found.call(skipped).status, found.call("skip").status]
    assert_equal "install_runtimes: [{\"watchOS\":[\"default\"]},{\"tvOS\":[\"default\"]}]", found.call(watch_only).withheld["26.7"][/install_runtimes.*(?=\))/]
  end

  # An image whose readme lists an Xcode its toolset does not is built
  # from another toolset than the one the watch reads, so nothing says
  # it has a ruby.
  def test_xcode_holds_back_a_version_the_toolset_does_not_list
    found = xcode("26.5", %w[26.7 26.5], "26.5" => "default")

    assert_equal [:withheld, "toolset-26.json lists no Xcode 26.7"], [found.status, found.withheld["26.7"]]
  end

  def test_xcode_fails_when_the_toolset_is_no_json_or_has_no_xcodes
    assert_match(/toolset-26\.json answered with no JSON/, xcode("26.5", %w[26.6 26.5], "<html>").error)
    assert_equal "#{XCODE_TOOLSET} lists no arm64 Xcodes", xcode("26.5", %w[26.6 26.5], "{}").error
  end

  UCRT64_DB = "https://repo.msys2.org/mingw/ucrt64/ucrt64.db"
  MSYS_DB = "https://repo.msys2.org/msys/x86_64/msys.db"

  # MSYS2's set as inputs/sources.yml pins it, of GCC, its ruby
  # library, and zlib, and MSYS2's make, whose desc names what MSYS2's
  # base system supplies.
  def msys2(gcc: "16.2.0-7", libgcc: { name: "mingw-w64-ucrt-x86_64-libgcc", version: "16.2.0-7" }, today: Date.new(2026, 12, 8))
    pins = {
"version" => "2026-12-05",
"x64-mingw-ucrt" => %w[
  mingw/ucrt64/mingw-w64-ucrt-x86_64-gcc-16.2.0-7-any.pkg.tar.zst
  mingw/ucrt64/mingw-w64-ucrt-x86_64-libgcc-16.2.0-7-any.pkg.tar.zst
  mingw/ucrt64/mingw-w64-ucrt-x86_64-zlib-1.4-2-any.pkg.tar.zst
  msys/x86_64/make-4.4.1-3-x86_64.pkg.tar.zst
].to_h { |path| [path, { "sha256" => "a" * 64, "signature" => "b" * 64 }] },
}
    ucrt64 = Msys2Databases.tar({ name: "mingw-w64-ucrt-x86_64-gcc", version: gcc, depends: %w[mingw-w64-ucrt-x86_64-cc-libs>=16 mingw-w64-ucrt-x86_64-zlib] },
      libgcc, { name: "mingw-w64-ucrt-x86_64-zlib", version: "1.4-2" })
    msys = Msys2Databases.tar({ name: "make", version: "4.4.1-3", arch: "x86_64", depends: %w[libintl sh] })
    entry = entry("msys2").slice("pins", "databases", "mirror")
    watch({ "msys2" => { "packages" => pins } }, "msys2" => entry).run(Answers.new(UCRT64_DB => ucrt64, MSYS_DB => msys,
      "https://repo.msys2.org/mingw/clangarm64/clangarm64.db" => Msys2Databases.tar({ name: "x", version: "1-1" })), today:).first
  end

  # MSYS2 replaces a package with each new build, so the set is behind
  # when its databases name another build of any of its packages, and
  # its new version is the day they were read.
  def test_an_msys2_set_is_behind_when_any_package_has_another_build
    current = msys2(libgcc: { name: "mingw-w64-ucrt-x86_64-libgcc", version: "16.2.0-7", provides: ["mingw-w64-ucrt-x86_64-cc-libs=16.2.0"] })
    rebuilt = msys2(gcc: "16.2.0-8", libgcc: { name: "mingw-w64-ucrt-x86_64-libgcc", version: "16.2.0-7", provides: ["mingw-w64-ucrt-x86_64-cc-libs"] })

    assert_equal [:current, "2026-12-05", nil], [current.status, current.current, current.newer]
    assert_equal [:newer, "2026-12-08"], [rebuilt.status, rebuilt.newer]
  end

  # A build that needs a package the set lacks would not link with the
  # set, so the set does not move: a person chooses what joins it. MSYS2's
  # own packages depend on its base system, which the set does not hold.
  def test_an_msys2_set_whose_packages_would_lack_a_dependency_is_an_error
    lacking = msys2(gcc: "16.2.0-8")
    gone = msys2(libgcc: { name: "mingw-w64-ucrt-x86_64-libstdc++", version: "16.2.0-7" })

    assert_equal "MSYS2's x64-mingw-ucrt set would lack what its packages depend on: mingw-w64-ucrt-x86_64-gcc needs mingw-w64-ucrt-x86_64-cc-libs>=16", lacking.error
    assert_equal "MSYS2's mingw/ucrt64 database no longer has mingw-w64-ucrt-x86_64-libgcc", gone.error
  end

  def test_todays_pins_and_todays_answers_leave_no_upstream_unread
    report = PinWatch.load(ROOT).run(Answers.new)

    assert_equal PinWatch.load(ROOT).upstreams.map(&:name), report.map(&:name)
    assert_empty report.select(&:error).map { |f| "#{f.name}: #{f.error}" }
  end

  def test_a_newer_release_in_the_line_is_the_next_version_and_a_newer_line_is_only_reported
    sources = { "mobile" => { "openssl" => { "version" => "3.6.4" } }, "musl-ruby" => { "openssl" => { "version" => "3.6.4" } } }
    found = finding(sources, "openssl")

    assert_equal [:newer, "3.6.4", "3.6.5", "4.1.0"], [found.status, found.current, found.newer, found.beyond]

    newest = finding(sources.transform_values { { "openssl" => { "version" => "3.6.5" } } }, "openssl")

    assert_equal [:beyond, nil, "4.1.0"], [newest.status, newest.newer, newest.beyond]
  end

  # zlib's deflateInit_ and inflateInit_ refuse a caller built against
  # another first character of the version (deflate.c, my_version[0]),
  # and its soname is libz.so.1; libxcrypt keeps libcrypt.so.1 through
  # 4.x, and a new soname would be another major. So each takes any
  # release of its major and reports the next major (rubies.md,
  # "Keeping the pins current").
  def test_zlib_and_libxcrypt_take_any_release_of_their_major_and_report_the_next_major
    releases = -> (*tags) { JSON.generate(tags.map { |tag| { "tag_name" => tag, "draft" => false, "prerelease" => false } }) }
    url = -> (repository) { "https://api.github.com/repos/#{repository}/releases?per_page=100" }
    zlib = finding({ "musl-ruby" => { "zlib" => { "version" => "1.3.2" } } }, "zlib", entry("zlib"), Answers.new(url.("madler/zlib") => releases.("v2.0", "v1.4", "v1.3.2")))
    xcrypt = finding({ "libxcrypt" => { "version" => "4.4.38" } }, "libxcrypt", entry("libxcrypt"), Answers.new(url.("besser82/libxcrypt") => releases.("v5.0.0", "v4.5.2", "v4.4.38")))

    assert_equal [:newer, "1.4", "2.0"], [zlib.status, zlib.newer, zlib.beyond]
    assert_equal [:newer, "4.5.2", "5.0.0"], [xcrypt.status, xcrypt.newer, xcrypt.beyond]
  end

  # musl's own site can be out of reach for hours, so the watch asks a
  # record that is kept elsewhere.
  def test_musls_release_is_read_with_its_own_site_out_of_reach
    answers = Answers.new
    found = finding({ "musl" => { "version" => "1.2.5" } }, "musl", entry("musl"), answers)

    assert_equal [:newer, "1.2.5", "1.2.6"], [found.status, found.current, found.newer]
    assert_empty answers.asked.grep(/musl\.libc\.org/)
  end

  def test_a_prerelease_counts_only_for_a_pin_that_is_one
    libyaml = finding({ "mobile" => { "libyaml" => { "version" => "0.2.5" } } }, "libyaml", entry("libyaml").merge("pins" => ["mobile.libyaml"]))
    agp = finding({ "mobile" => { "agp" => "9.4.1" } }, "agp", AGP)
    ruby = -> (version, *released) { finding({ "ruby" => { "version" => version } }, "ruby", entry("ruby").merge("pins" => ["ruby"]), Answers.new(RUBY_LIST => ruby_list(*released))) }

    assert_equal "0.2.6", libyaml.newer, "GitHub marks 0.2.6-rc.1 a prerelease"
    assert_equal "9.5.2", agp.newer, "9.6.0-alpha05 is a prerelease"
    assert_equal "4.1.0-preview2", ruby.("4.1.0-preview1", "4.1.0-preview2").newer
    assert_nil ruby.("4.0.1", "4.0.1", "4.1.0-preview2").newer, "a prerelease does not count for a release"
    assert_nil ruby.("4.1.0-preview2", "4.2.0-preview1", "4.1.0-preview2").newer, "a preview of a later version does not count for a preview"
    assert_equal "4.2.0", ruby.("4.1.0-preview2", "4.2.0", "4.2.0-preview1", "4.1.0-preview2").newer
  end

  def test_versions_are_compared_as_numbers_dates_included
    found = finding({ "mobile" => { "ca-certificates" => { "version" => "cacert-2026-03-19" } } }, "cacert", CURL)
    llvm = finding({ "llvm" => { "version" => "23.1.4" } }, "llvm", LLVM)

    assert_equal ["2026-03-19", "2026-11-05"], [found.current, found.newer]
    assert_equal "23.1.6", llvm.newer, "23.1.10 would be newer still, not older"
  end

  # crates.io's index lists every release of webpki-root-certs, a line
  # of JSON each, and a release crates.io has yanked is no release to
  # move to.
  def test_the_ca_certificates_are_watched_by_crates_ios_index_without_a_yanked_release
    sources = { "mobile" => { "ca-certificates" => { "version" => "1.0.10" } }, "musl-ruby" => { "ca-certificates" => { "version" => "1.0.10" } } }
    yanked = "#{File.read(File.join(ANSWERS, 'index.crates.io_we_bp_webpki_root_certs'))}" \
      "{\"name\":\"webpki-root-certs\",\"vers\":\"1.0.13\",\"cksum\":\"#{'ab' * 32}\",\"yanked\":true}\n"

    assert_equal "1.0.12", finding(sources, "ca-certificates").newer
    assert_equal "1.0.12", finding(sources, "ca-certificates", entry("ca-certificates"), Answers.new(entry("ca-certificates").fetch("page") => yanked)).newer
  end

  def test_a_listing_names_only_what_its_pattern_takes
    stable = '<remotePackage path="ndk;30.0.1"><channelRef ref="channel-0"/></remotePackage>'
    beta = '<remotePackage path="ndk;31.0.1"><channelRef ref="channel-1"/></remotePackage>'
    found = finding({ "mobile" => { "ndk" => { "revision" => "29.0.1" } } }, "ndk", entry("ndk"),
      Answers.new(entry("ndk")["page"] => "#{beta}\n#{stable}\n"))
    # rv-ruby, the Mac's Ruby until 2026-11-22, as inputs/upstreams.yml
    # watched it: its listing has a rolling tag beside its dated ones.
    rv_ruby = { "pins" => ["ruby"], "field" => "release", "github" => "spinel-coop/rv-ruby", "tag" => '\A(?<version>\d{8})\z' }
    rv = finding({ "ruby" => { "release" => "20261023" } }, "rv-ruby", rv_ruby)

    assert_equal "30.0.1", found.newer, "only the stable channel counts"
    assert_equal "20261119", rv.newer, "rubies, the rolling tag, is not a version"
  end

  def test_pins_that_disagree_are_an_error
    sources = { "mobile" => { "libffi" => { "version" => "3.5.2" } }, "musl-ruby" => { "libffi" => { "version" => "3.5.1" } } }
    found = finding(sources, "libffi")

    assert_equal :error, found.status
    assert_equal "mobile.libffi, musl-ruby.libffi hold different versions: 3.5.2, 3.5.1", found.error
  end

  def test_an_upstream_that_cannot_be_read_is_an_error_and_the_rest_are_still_asked
    sources = { "libxcrypt" => { "version" => "4.5.1" }, "rcedit" => { "version" => "2.0.0" }, "nsis" => { "version" => "3.13" } }
    upstreams = { "libxcrypt" => entry("libxcrypt"), "rcedit" => RCEDIT, "nsis" => NSIS }
    answers = Answers.new(PinWatch::Upstream.from("libxcrypt", entry("libxcrypt")).url => PinWatch::Error.new("answered 503"),
      NSIS["page"] => "<rss>nothing</rss>")
    report = watch(sources, upstreams).run(answers)

    assert_equal %i[error current error], report.map(&:status)
    assert_equal "answered 503", report[0].error
    assert_match(/lists no version that/, report[2].error)
  end

  def test_each_url_is_asked_once
    sources = { "mobile" => { "openssl" => { "version" => "3.6.5" } }, "musl-ruby" => { "openssl" => { "version" => "3.6.5" } } }
    answers = Answers.new
    watch(sources, "openssl" => entry("openssl"), "also" => entry("openssl")).run(answers)

    assert_equal ["https://api.github.com/repos/openssl/openssl/releases?per_page=100"], answers.asked
  end

  def test_the_fetch_follows_a_redirect_and_refuses_a_failure
    server = LoopbackServer.new("/moved" => [302, { "Location" => "/here" }, ""], "/here" => [200, {}, "listing"], "/gone" => [404, {}, "no"])
    fetch = PinWatch::Fetch.new(timeout: 5)

    assert_equal "listing", fetch.call(server.url("/moved"))
    error = assert_raises(PinWatch::Error) { fetch.call(server.url("/gone")) }
    assert_equal "#{server.url('/gone')} answered 404", error.message
  ensure
    server&.stop
  end

  def test_the_fetch_posts_json_and_refuses_a_failure
    server = LoopbackServer.new("/query" => [200, {}, '{"vulns":[]}'], "/wrong" => [400, {}, "no"])
    fetch = PinWatch::Fetch.new(timeout: 5)

    assert_equal '{"vulns":[]}', fetch.post(server.url("/query"), '{"version":"1.4"}')
    assert_equal ["POST /query"], server.calls
    assert_equal ['{"version":"1.4"}'], server.bodies
    assert_equal "#{server.url('/wrong')} answered 400", assert_raises(PinWatch::Error) { fetch.post(server.url("/wrong"), "{}") }.message
  ensure
    server&.stop
  end

  # GitHub's API pages a repository's security advisories by a cursor,
  # which only the Link header of each page names.
  def test_the_fetch_follows_each_page_to_the_next_until_one_names_none
    server = nil
    page = -> (body, *links) { -> { [200, { "Link" => links.map { |path, rel| "<#{server.url(path)}>; rel=\"#{rel}\"" }.join(", ") }, body] } }
    server = LoopbackServer.new("/list" => page.("[1]", ["/list?after=a", "next"]),
      "/list?after=a" => page.("[2]", ["/list?after=b", "next"], ["/list", "prev"]),
      "/list?after=b" => page.("[3]", ["/list?after=a", "prev"]),
      "/loop" => page.("[]", ["/loop", "next"]))
    fetch = PinWatch::Fetch.new(timeout: 5)

    assert_equal ["[1]", "[2]", "[3]"], fetch.pages(server.url("/list"))
    error = assert_raises(PinWatch::Error) { fetch.pages(server.url("/loop")) }
    assert_equal "#{PinWatch::Fetch::PAGES} pages of #{server.url('/loop')} and still more", error.message
  ensure
    server&.stop
  end

  # GitHub's API answers 403 or 429 with x-ratelimit-remaining 0 when a
  # caller's allowance is spent ("Rate limits for the REST API",
  # docs.github.com), which the run's reader must not take for a
  # missing release.
  def test_the_fetch_says_when_a_rate_limit_is_spent
    spent = { "x-ratelimit-remaining" => "0", "x-ratelimit-reset" => "1795368308" }
    server = LoopbackServer.new("/spent" => [403, spent, "{}"], "/slow" => [429, spent, "{}"], "/denied" => [403, {}, "no"])
    anonymous = PinWatch::Fetch.new(timeout: 5)
    with_token = PinWatch::Fetch.new(token: "t", timeout: 5)

    error = assert_raises(PinWatch::Error) { anonymous.call(server.url("/spent")) }
    assert_equal "#{server.url('/spent')} answered 403: its rate limit for this caller is spent until 2026-11-22T17:25:08Z, " \
      "and it was asked with no token (GITHUB_TOKEN), which GitHub allows 60 requests an hour", error.message
    error = assert_raises(PinWatch::Error) { with_token.call(server.url("/slow")) }
    assert_equal "#{server.url('/slow')} answered 429: its rate limit for this caller is spent until 2026-11-22T17:25:08Z",
      error.message
    assert_equal "#{server.url('/denied')} answered 403", assert_raises(PinWatch::Error) { anonymous.call(server.url("/denied")) }.message
  ensure
    server&.stop
  end

  HELD = { "pins" => ["tool"], "github" => "owner/tool", "tag" => '\Av(?<version>\d+\.\d+\.\d+)\z', "hold" => "A person reads its release notes." }.freeze

  def releases(*dated)
    JSON.generate(dated.map { |tag, published| { "tag_name" => tag, "draft" => false, "prerelease" => false, "published_at" => published } })
  end

  def test_a_held_pin_behind_is_reported_and_fails_only_once_it_has_been_behind_longer_than_the_stated_days
    body = releases(["v1.0.6", "2026-11-17T16:32:45Z"], ["v1.0.5", "2026-11-03T21:35:47Z"], ["v1.0.4", "2026-10-20T13:03:13Z"])
    answers = Answers.new(PinWatch::Upstream.from("tool", HELD).url => body)
    held = -> (today) { watch({ "tool" => { "version" => "1.0.4" } }, "tool" => HELD).run(answers, today:).first }
    day = Date.new(2026, 11, 3) + PinWatch::HELD_DAYS

    assert_equal [:held, "1.0.6", "2026-11-03", "A person reads its release notes."],
      [held.(day).status, held.(day).newer, held.(day).since, held.(day).held], "behind since the oldest release newer than the pin"
    assert_equal :overdue, held.(day + 1).status
    assert_equal :newer, watch({ "tool" => { "version" => "1.0.4" } }, "tool" => HELD.except("hold")).run(answers, today: day + 1).first.status,
      "a pin nobody holds is the move's, however long it has been behind"
  end

  # Ruby's list dates each release, so a held pin of Ruby is overdue
  # HELD_DAYS after the oldest release newer than it.
  def test_a_held_pin_of_ruby_is_dated_by_rubys_list_and_is_overdue_after_the_held_days
    entry = entry("ruby").merge("hold" => "A person takes this step.")
    day = Date.new(2026, 11, 2)
    held = -> (today) { ruby_finding("4.1.0-preview1", ruby_list("4.1.0-preview2", "4.1.0-preview1"), {}, entry, today:).first }

    assert_equal [:held, "4.1.0-preview2", "2026-11-02"], [held.(day).status, held.(day).newer, held.(day).since]
    assert_equal :held, held.(day + PinWatch::HELD_DAYS).status
    assert_equal :overdue, held.(day + PinWatch::HELD_DAYS + 1).status
  end

  def test_a_release_of_ruby_whose_tarball_can_be_downloaded_is_the_pins_next_version
    found, answers = ruby_finding("4.1.0", ruby_list("4.1.1", "4.1.0", "4.0.10"))

    assert_equal [:newer, "4.1.1", {}], [found.status, found.newer, found.withheld]
    assert_equal [ruby_file("4.1.1")], answers.sought, "one request, to the tarball of the one release newer than the pin"
  end

  # Ruby listed 4.1.0 on 2026-12-25 some 35 minutes before its tarball
  # could be downloaded.
  def test_a_release_of_ruby_listed_before_its_tarball_can_be_downloaded_is_on_its_way_and_no_error
    found, = ruby_finding("4.1.0", ruby_list("4.1.1", "4.1.0"), { ruby_file("4.1.1") => false })

    assert_equal [:withheld, nil, nil], [found.status, found.newer, found.error]
    assert_equal "withheld ruby               4.1.0 held back from 4.1.1: it is on its way: Ruby lists it, and its tarball can't be downloaded yet", found.summary
    assert_equal 0, PinWatch.exit_status([found])
  end

  def test_a_release_of_ruby_on_its_way_keeps_the_pin_from_no_older_release
    found, = ruby_finding("4.1.0", ruby_list("4.1.2", "4.1.1", "4.1.0"), { ruby_file("4.1.2") => false })

    assert_equal [:newer, "4.1.1", ["4.1.2"]], [found.status, found.newer, found.withheld.keys]
  end

  # A server that can't answer says nothing of whether the release is out.
  def test_a_tarball_of_ruby_the_watch_cannot_ask_about_is_an_error
    found, = ruby_finding("4.1.0", ruby_list("4.1.1", "4.1.0"), { ruby_file("4.1.1") => PinWatch::Error.new("the server answered 503") })

    assert_equal [:error, "the server answered 503"], [found.status, found.error]
  end

  # The list goes back to 2002, and its older entries give less: some
  # have no SHA-256, and 1.8 to 2.0 have patch levels, such as
  # 2.0.0-p648, which are no version the pin can hold.
  def test_the_versions_of_rubys_list_are_its_releases_previews_and_rcs
    upstream = PinWatch::Upstream.from("ruby", entry("ruby"))

    assert_equal %w[4.1.0 4.1.0-preview2 4.1.0-preview1 4.0.10 3.4.0-rc1 2.4.1 1.9.3-rc1], upstream.versions(Answers.new.call(RUBY_LIST))
  end

  # Ruby's maintainers write the list by hand, so what a YAML reader takes
  # as the same has to read the same: comments, quotes, the order of the
  # keys, and an entry that gives no tarball yet.
  def test_rubys_list_is_read_as_yaml_whatever_its_layout
    list = <<~YAML
      # 4.1 series
      - url: {gz: "#{ruby_file('4.1.1')}"}
        date: "2026-11-02"
        version: '4.1.1' # a security release
      - version: 4.1.2
        date: 2026-11-03
    YAML
    found, = ruby_finding("4.1.0", list)

    assert_equal [:newer, "4.1.1", "2026-11-02", ["4.1.2"]], [found.status, found.newer, found.since, found.withheld.keys]
  end

  def test_an_answer_that_is_no_list_of_rubys_releases_is_an_error
    found = -> (answer) { ruby_finding("4.1.0", answer).first.error }

    assert_match(/\A#{Regexp.escape(RUBY_LIST)} is no list of Ruby's releases: /, found.("- version: [4.1.1"))
    assert_equal "#{RUBY_LIST} is no list of Ruby's releases", found.("<html>rate limited</html>")
    assert_match(/\A#{Regexp.escape(RUBY_LIST)} lists no version /, found.("[]"))
  end

  def test_the_fetch_asks_whether_a_server_serves_a_file_by_a_head_request
    server = LoopbackServer.new("/moved" => [302, { "Location" => "/file" }, ""], "/file" => [200, {}, "bytes"], "/down" => [503, {}, "no"])
    fetch = PinWatch::Fetch.new(timeout: 5)

    assert fetch.serves?(server.url("/moved"))
    assert_equal ["HEAD /moved", "HEAD /file"], server.calls
    refute fetch.serves?(server.url("/gone"))
    assert_equal "#{server.url('/down')} answered 503", assert_raises(PinWatch::Error) { fetch.serves?(server.url("/down")) }.message
  ensure
    server&.stop
  end

  # What the watch finds for +name+'s pin at +pin+ on +today+, from the
  # first page of its releases as GitHub listed it on 2026-11-22, with the
  # day each was published, saved as dated_OWNER_REPOSITORY_releases.
  # RubyInstaller's releases, a history of a line that went quiet for 269
  # days, which the fixture dated_oneclick_rubyinstaller2_releases holds.
  RUBYINSTALLER = {
    "github" => "oneclick/rubyinstaller2",
    "tag" => '\ARubyInstaller-(?<version>\d+\.\d+\.\d+)-\d+\z',
    "line" => 2,
  }.freeze

  def dated(name, pin, today, upstream = entry(name))
    upstream = upstream.merge("pins" => ["tool"])
    url = PinWatch::Upstream.from(name, upstream).url
    body = File.read(File.join(ANSWERS, "dated_#{url[%r{repos/([^/]+/[^/]+)/}, 1].tr('/', '_')}_releases"))
    watch({ "tool" => { "version" => pin } }, name => upstream).run(Answers.new(url => body), today:).first
  end

  # The watch cannot read when an upstream stops a line, so it reads the
  # days the upstream released on (rubies.md, "A line that has ended").
  # OpenSSL never went more than 118 days between releases on the page,
  # so the floor of 180 days holds: 3.3's last release, 3.3.7, came out
  # on 2026-04-07, and newer lines released four times before 2026-10-04.
  # RubyInstaller once went 269 days with none, so a line of Ruby's is
  # called ended only after 1.5 times that.
  def test_a_line_has_ended_once_newer_lines_have_released_three_times_since_its_last_and_it_is_quieter_than_its_upstream_ever_was
    before = dated("openssl", "3.3.7", Date.new(2026, 10, 4))

    assert_equal [:beyond, "2026-04-07"], [before.status, before.last], "180 days after its last release, and not more"
    assert_equal :ended, dated("openssl", "3.3.7", Date.new(2026, 10, 5)).status
    assert_equal :beyond, dated("rubyinstaller", "3.1.7", Date.new(2026, 5, 3), RUBYINSTALLER).status, "3.1.7 came out on 2025-03-26"
    assert_equal :ended, dated("rubyinstaller", "3.1.7", Date.new(2026, 5, 4), RUBYINSTALLER).status
    lined = HELD.except("hold").merge("line" => 1)
    three = releases(["v2.0.2", "2026-03-01T00:00:00Z"], ["v2.0.1", "2026-02-01T00:00:00Z"], ["v2.0.0", "2026-01-15T00:00:00Z"],
      ["v1.0.0", "2026-01-01T00:00:00Z"])
    assert_equal :ended, watch({ "tool" => { "version" => "1.0.0" } }, "tool" => lined)
      .run(Answers.new(PinWatch::Upstream.from("tool", lined).url => three), today: Date.new(2026, 7, 1)).first.status, "three days are enough"
    unlisted = dated("openssl", "1.1.1", Date.new(2026, 11, 22))

    assert_equal [:ended, "2023-02-01"], [unlisted.status, unlisted.last],
      "the pattern takes none of 1.1.1's tags (OpenSSL_1_1_1w), so it last released before anything the page lists"
  end

  # The rule reverted on 2026-11-23 called a line ended a year after the
  # first release beyond it, which called OpenSSL's long-term 3.5 ended
  # two months after its last release.
  def test_a_line_still_releasing_or_whose_upstream_is_quiet_too_has_not_ended
    today = Date.new(2026, 11, 22)
    pinned = dated("openssl", "3.6.5", today)

    assert_equal [:beyond, "2026-09-29", { "last" => "2026-09-29" }], [pinned.status, pinned.last, pinned.to_h.slice("last")]
    assert_equal %i[beyond beyond], [dated("openssl", "3.5.9", today).status, dated("openssl", "3.0.22", today).status]
    assert_equal :beyond, dated("openssl", "3.0.22", Date.new(2027, 11, 22)).status,
      "newer lines released on two days since 3.0.22, so the page says no more than that OpenSSL has been quiet"
  end

  # GNU's listing of GMP dates nothing the watch reads, so the watch
  # can't tell when a line of it has ended, and reports only what is
  # beyond.
  def test_an_upstream_that_dates_nothing_never_ends_a_line
    body = %w[6.3.0 7.0.0].map { |version| "<a href=\"gmp-#{version}.tar.xz\">" }.join("\n")
    found = watch({ "gmp" => { "version" => "6.3.0" } }, "gmp" => entry("gmp").merge("line" => 1))
      .run(Answers.new(entry("gmp")["page"] => body), today: Date.new(2036, 1, 1)).first

    assert_equal [:beyond, nil, "7.0.0"], [found.status, found.last, found.beyond]
  end

  def test_every_line_that_ships_is_dated_by_an_upstream_with_a_line_whose_releases_github_dates
    upstreams = PinWatch.load(ROOT).upstreams.select(&:line)
    dated = upstreams.select(&:github?).flat_map(&:pins)
    undated = upstreams.select(&:ships).reject { |upstream| upstream.github? || upstream.pins.intersect?(dated) }

    assert_empty undated.map(&:name), "the end of a line nothing dates would pass unheard"
  end

  # Releases GitHub marks as prereleases are left out unless the pin is a
  # prerelease of the same version.
  def test_a_github_prerelease_counts_when_the_pin_is_a_prerelease_of_its_version_and_not_when_it_is_a_release
    tool = HELD.except("hold").merge("tag" => '\Av(?<version>\d+\.\d+\.\d+(?:-rc\d+)?)\z')
    url = PinWatch::Upstream.from("tool", tool).url
    body = JSON.generate([["v1.1.0-rc1", true], ["v1.0.0-rc2", true], ["v1.0.0-rc1", true], ["v1.0.0", false]].map do |tag, pre|
      { "tag_name" => tag, "draft" => false, "prerelease" => pre }
    end)
    found = -> (pin) { watch({ "tool" => { "version" => pin } }, "tool" => tool).run(Answers.new(url => body)).first }

    assert_equal [:newer, "1.0.0"], [found.("1.0.0-rc1").status, found.("1.0.0-rc1").newer], "a prerelease pin takes its own release, not a later version's prerelease"
    assert_equal [:current, nil], [found.("1.0.0").status, found.("1.0.0").newer], "a release pin takes no prerelease"
  end

  # A move the build cop reverted turned trunk red at that release, and
  # moving to it again would only turn trunk red again; a newer release
  # may hold the fix.
  def test_a_pin_is_held_back_from_the_release_a_reverted_move_took_it_to_and_from_no_newer_one
    sources = { "mobile" => { "openssl" => { "version" => "3.6.4" } }, "musl-ruby" => { "openssl" => { "version" => "3.6.4" } } }
    hold = -> (version) { { "version" => version, "run" => "https://github.com/outfit-rb/build-tools/actions/runs/1" } }
    watched = -> (reverted) { PinWatch.new(sources:, upstreams: [PinWatch::Upstream.from("openssl", entry("openssl"), reverted)], unwatched: {}).run(Answers.new).first }

    held = watched.(hold.("3.6.5"))
    cleared = watched.(hold.("3.6.4.1"))

    assert_equal [:reverted, "3.6.5", hold.("3.6.5")], [held.status, held.newer, held.to_h["reverted"]]
    assert_equal [:newer, nil], [cleared.status, cleared.reverted]
    assert_equal 0, PinWatch.exit_status([held]), "the hold's issue calls a person, not the watch's failure"
  end

  def test_the_watch_reads_each_hold_from_the_reverted_list
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "inputs"))
      FileUtils.cp(File.join(ROOT, "inputs/sources.yml"), File.join(root, "inputs"))
      text = File.read(File.join(ROOT, "inputs/upstreams.yml")).sub(/^reverted:.*\z/m, "")
      File.write(File.join(root, "inputs/upstreams.yml"), "#{text}reverted:\n  libffi: {version: 9.9.9, run: https://example.com/1}\n")
      upstreams = PinWatch.load(root).upstreams.to_h { |upstream| [upstream.name, upstream.reverted] }

      assert_equal({ "version" => "9.9.9", "run" => "https://example.com/1" }, upstreams.fetch("libffi"))
      assert_nil upstreams.fetch("zlib")
    end
  end

  def test_the_watch_fails_for_an_unread_upstream_an_overdue_hold_or_an_ended_line_and_not_for_a_hold_in_time
    found = -> (status) { Struct.new(:status).new(status) }

    assert_equal 0, PinWatch.exit_status([found.(:current), found.(:held), found.(:beyond), found.(:reverted)])
    assert_equal 3, PinWatch.exit_status([found.(:held), found.(:newer)])
    assert_equal 1, PinWatch.exit_status([found.(:newer), found.(:overdue)])
    assert_equal 1, PinWatch.exit_status([found.(:newer), found.(:error)])
    assert_equal 1, PinWatch.exit_status([found.(:newer), found.(:ended)])
  end

  # An Alpine index as Alpine serves one: a gzip member holding the
  # signature's tar entry, with no end of archive, then one holding the
  # index, whose blocks +served+ gives as package => version.
  def apkindex(served)
    text = served.map { |package, version| "P:#{package}\nV:#{version}\nA:x86_64\nt:1763000000\n\n" }.join
    gzip = lambda do |entries, close|
      tar = StringIO.new(+"".b)
      writer = Gem::Package::TarWriter.new(tar)
      entries.each { |name, body| writer.add_file_simple(name, 0o644, body.bytesize) { |io| io.write(body) } }
      writer.close if close
      Zlib.gzip(tar.string)
    end
    gzip.([[".SIGN.RSA.key.rsa.pub", "signature"]], false) + gzip.([["DESCRIPTION", "v3.24"], ["APKINDEX", text]], true)
  end

  def alpine(version, x86_64:, aarch64: x86_64, community: {}, index: nil)
    sources = { "alpine-packages" => { "glib" => version } }
    entries = { "alpine-packages" => entry("alpine-packages") }
    upstreams = PinWatch.watched(entries, sources).map { |name, upstream| PinWatch::Upstream.from(name, upstream) }
    bodies = { "x86_64" => x86_64, "aarch64" => aarch64 }.flat_map do |arch, served|
      %w[main community].map do |repository|
        url = "https://dl-cdn.alpinelinux.org/alpine/v3.24/#{repository}/#{arch}/APKINDEX.tar.gz"
        [url, index || apkindex((repository == "main") ? { "glib" => served }.compact : community)]
      end
    end
    PinWatch.new(sources:, upstreams:, unwatched: {}).run(Answers.new(bodies.to_h)).first
  end

  def test_an_alpine_package_is_current_while_its_branch_serves_any_build_of_the_pinned_upstream_version
    rebuilt = alpine("2.88.4-r0", x86_64: "2.88.4-r1")
    older = alpine("2.88.4-r1", x86_64: "2.88.4-r0")
    apart = alpine("2.88.4-r0", x86_64: "2.88.4-r1", aarch64: "2.88.4-r2")

    assert_equal ["alpine-packages.glib", :current, "2.88.4-r0", nil], [rebuilt.name, rebuilt.status, rebuilt.current, rebuilt.newer],
      "a rebuild changes no upstream version, and apk's ~ installs it"
    assert_equal [:current, nil], [older.status, older.newer]
    assert_equal [:current, nil], [apart.status, apart.newer], "each architecture serves a build of the pinned version"
    assert_equal :current, alpine("2.88.4-r1", x86_64: "2.88.4-r1").status
  end

  def test_an_alpine_package_is_behind_when_its_branch_serves_another_upstream_version
    newer = alpine("2.88.4-r0", x86_64: "2.88.5-r0")
    older = alpine("2.88.5-r0", x86_64: "2.88.4-r3")

    assert_equal ["alpine-packages.glib", ["alpine-packages.glib"], :newer, "2.88.4-r0", "2.88.5-r0"],
      [newer.name, newer.pins, newer.status, newer.current, newer.newer], "the move writes the full version of the build served"
    assert_equal "2.88.4-r3", older.newer, "what the branch serves is the only version that installs, whatever its number"
  end

  def test_an_alpine_package_its_architectures_serve_differently_or_not_at_all_is_an_error
    apart = alpine("2.88.4-r0", x86_64: "2.88.5-r0", aarch64: "2.88.4-r1")
    differ = alpine("2.88.4-r0", x86_64: "2.88.5-r0", aarch64: "2.88.5-r1")
    missing = alpine("2.88.4-r0", x86_64: nil)

    assert_equal "Alpine's indexes serve glib 2.88.5-r0 on x86_64 and 2.88.4-r1 on aarch64, and no one build of it on every architecture", apart.error
    assert_equal "Alpine's indexes serve glib 2.88.5-r0 on x86_64 and 2.88.5-r1 on aarch64, and no one build of it on every architecture", differ.error
    assert_equal "Alpine's indexes serve no glib on x86_64 or on aarch64", missing.error
    assert_equal :current, alpine("2.88.4-r0", x86_64: nil, community: { "glib" => "2.88.4-r0" }).status, "a package may be in either repository"
  end

  # An Alpine package whose code a ruby carries has entries in the
  # license map, which its move rewrites, and its move is news for an
  # app's developer; one that only builds or checks has neither. libgcc,
  # Rust's standard library, and musl's start files are compiled into the
  # musl rubies.
  def test_an_alpine_package_ships_when_the_license_map_records_what_it_compiles_in
    sources = YAML.safe_load_file(File.join(ROOT, "inputs/sources.yml"))
    packages = PinWatch.watched({ "alpine-packages" => entry("alpine-packages") }, sources)

    assert_equal(%w[gcc musl-dev rust], packages.select { |_, upstream| upstream.fetch("ships", true) }.map { |_, upstream| upstream.fetch("package") }.sort)
    packages.each_value do |upstream|
      assert_equal upstream.fetch("ships", true), upstream.key?("licenses"), "alpine-packages.#{upstream.fetch('package')} ships only with entries in the license map"
    end
  end

  def test_every_package_alpine_packages_sh_installs_is_pinned_and_every_pin_is_installed
    script = File.read(File.join(ROOT, ".github/scripts/alpine-packages.sh"))
    installed = script.scan(/^\s+\w+\) names="([^"]*)"/).flatten.flat_map(&:split).uniq
    pinned = YAML.safe_load_file(File.join(ROOT, "inputs/sources.yml")).fetch("alpine-packages").keys

    refute_empty installed
    assert_equal pinned.sort, installed.sort
  end

  def test_every_held_pin_is_dated_by_github_by_rubys_list_or_by_a_held_upstream_that_is
    upstreams = PinWatch.load(ROOT).upstreams
    dated = upstreams.select { |upstream| upstream.hold && (upstream.github? || upstream.ruby) }.flat_map(&:pins)
    undated = upstreams.select(&:hold).reject { |upstream| upstream.github? || upstream.ruby || upstream.pins.intersect?(dated) }

    assert_empty undated.map(&:name), "a held pin nothing dates could stay behind for ever and never call a person"
  end

  def test_an_alpine_package_one_architecture_lacks_is_an_error_that_says_which
    lacking = alpine("2.88.4-r0", x86_64: "2.88.5-r0", aarch64: nil)

    assert_equal "Alpine's indexes serve glib 2.88.5-r0 on x86_64 and nothing on aarch64, and no one build of it on every architecture", lacking.error
  end

  def test_an_alpine_index_that_is_no_gzip_or_holds_no_apkindex_is_an_error
    tar = StringIO.new(+"".b)
    writer = Gem::Package::TarWriter.new(tar)
    writer.add_file_simple("DESCRIPTION", 0o644, 4) { |io| io.write("v3.") }
    writer.close

    assert_match(%r{\Ahttps://dl-cdn\.alpinelinux\.org/\S+/APKINDEX\.tar\.gz is no Alpine index: }, alpine("2.88.4-r0", x86_64: "x", index: "plain text").error)
    assert_match(%r{\Ahttps://dl-cdn\.alpinelinux\.org/\S+/APKINDEX\.tar\.gz holds no APKINDEX\z}, alpine("2.88.4-r0", x86_64: "x", index: Zlib.gzip(tar.string)).error)
  end

  def test_a_listing_that_is_no_json_is_an_error
    url = PinWatch::Upstream.from("tool", HELD).url
    found = watch({ "tool" => { "version" => "1.0.0" } }, "tool" => HELD.except("hold")).run(Answers.new(url => "<html>rate limited</html>")).first

    assert_equal :error, found.status
    assert_match(/\A#{Regexp.escape(url)} answered with no JSON: /, found.error)
  end

  # A prerelease counts only for a pin that is one, which a pin that is
  # no version at all can't be, so the watch reads no release of a
  # listing that holds prereleases alone, and can't compare a release.
  def test_a_pin_that_is_no_version_is_an_error_beside_a_release_and_no_prerelease_counts_for_it
    url = PinWatch::Upstream.from("tool", HELD).url
    release = { "tag_name" => "v1.0.0", "draft" => false, "prerelease" => false }
    preview = { "tag_name" => "v1.1.0", "draft" => false, "prerelease" => true }
    found = -> (listing) { watch({ "tool" => { "version" => "latest" } }, "tool" => HELD.except("hold")).run(Answers.new(url => JSON.generate(listing))).first }

    assert_equal [:error, "latest is not a version"], [found.([preview, release]).status, found.([preview, release]).error]
    assert_match(/lists no version that .* matches\z/, found.([preview]).error)
  end

  def test_the_fetch_sends_its_token_and_githubs_media_type_to_githubs_api_alone
    server = LoopbackServer.new("/list" => [200, {}, "[]"])
    github = { api: "127.0.0.1", timeout: 5 }
    [{ **github }, { token: "", **github }, { token: "t", **github }, { token: "t", timeout: 5 }].each do |options|
      PinWatch::Fetch.new(**options).call(server.url("/list"))
    end
    media = "application/vnd.github+json"

    assert_equal [nil, nil, "Bearer t", nil], server.authorizations
    assert_equal [media, media, media, "*/*"], server.headers.map { |headers| headers["accept"] }
  ensure
    server&.stop
  end

  def test_the_fetch_says_when_a_server_hangs_up
    server = HangUpServer.new

    assert_match(/\A#{Regexp.escape(server.url('/x'))} could not be read: /, assert_raises(PinWatch::Error) { PinWatch::Fetch.new(timeout: 5).call(server.url("/x")) }.message)
  ensure
    server&.stop
  end

  # DNS takes no label longer than 63 characters, so the lookup of this
  # host fails without a query leaving the computer.
  def test_an_upstream_whose_host_cannot_be_looked_up_fails_alone
    server = LoopbackServer.new("/releases" => [200, {}, "v2.0"])
    gone = "https://#{'a' * 64}.invalid/releases"
    upstreams = { "gone" => gone, "here" => server.url("/releases") }.to_h do |name, url|
      [name, { "pins" => [name], "page" => url, "pattern" => 'v(?<version>\d+\.\d+)' }]
    end

    failed, moved = watch({ "gone" => "1.0", "here" => "1.0" }, upstreams).run(PinWatch::Fetch.new(timeout: 5))

    assert_equal ["gone", :error], [failed.name, failed.status]
    assert_match(/\A#{Regexp.escape(gone)} could not be read: /, failed.error)
    assert_equal [:newer, "2.0"], [moved.status, moved.newer]
  ensure
    server&.stop
  end

  # +programs+ are the tools a computer has, which record their calls and
  # print nothing, and the only ones on the PATH the fetch is given.
  def unpacked_with(*programs, statuses: {})
    server = LoopbackServer.new("/db" => [200, {}, "packed"])
    tools = FakeTools.new(*programs, statuses:)
    fetch = PinWatch::Fetch.new(timeout: 5, env: tools.env.merge("PATH" => tools.folder, **ENV.slice("PATHEXT")))
    yield fetch, server.url("/db"), tools
  ensure
    tools&.remove
    server&.stop
  end

  def test_the_fetch_unpacks_a_zstandard_file_with_zstd_when_the_computer_has_it
    unpacked_with("zstd", "7zz") do |fetch, url, tools|
      assert_equal "", fetch.zstd(url)
      assert_match(/\Azstd -dc --long=31 \S+\z/, tools.commands.fetch(0))
      assert_equal 1, tools.commands.size
    end
  end

  def test_the_fetch_unpacks_a_zstandard_file_with_7zz_when_the_computer_has_no_zstd
    unpacked_with("7zz") do |fetch, url, tools|
      assert_equal "", fetch.zstd(url)
      assert_match(/\A7zz x -so -bd \S+\z/, tools.commands.fetch(0))
    end
  end

  def test_the_fetch_says_when_the_computer_has_neither_zstd_nor_7zz
    unpacked_with do |fetch, url, _tools|
      assert_match(/\Aunpacking \S+ needs zstd or 7-Zip's 7zz on PATH\z/, assert_raises(PinWatch::Error) { fetch.zstd(url) }.message)
    end
  end

  def test_the_fetch_says_when_zstd_finds_a_file_that_is_no_zstandard_file
    unpacked_with("zstd", statuses: { "zstd" => 1 }) do |fetch, url, _tools|
      assert_equal "#{url} is no Zstandard file", assert_raises(PinWatch::Error) { fetch.zstd(url) }.message
    end
  end

  def finding_of(**changes)
    PinWatch::Finding.new(name: "libffi", pins: ["mobile.libffi"], ships: true, current: "3.5.2", newer: nil, beyond: nil, error: nil, held: nil,
      since: nil, overdue: false, reverted: nil, last: nil, ended: false, withheld: {}, **changes)
  end

  def test_a_finding_is_summarized_by_its_status_its_name_and_what_the_watch_found
    behind = finding_of(newer: "3.8.1", since: "2026-11-03", beyond: "4.0.0")
    held = finding_of(newer: "3.8.1", since: "2026-11-03", held: "A person reads its notes.")
    reverted = finding_of(newer: "3.8.1", reverted: { "version" => "3.8.1", "run" => "https://example.com/runs/1" })
    reverted_by_commit = finding_of(newer: "3.8.1", reverted: { "version" => "3.8.1", "revert" => "abc123" })

    assert_equal "newer    libffi             3.5.2 -> 3.8.1 (beyond its line: 4.0.0) (since 2026-11-03)", behind.summary
    assert_equal "held     libffi             3.5.2 -> 3.8.1 (since 2026-11-03) held for a person, who has #{PinWatch::HELD_DAYS} days: A person reads its notes.", held.summary
    assert_equal "reverted libffi             3.5.2 -> 3.8.1 held back: its move to that release was reverted (https://example.com/runs/1)", reverted.summary
    assert_includes reverted_by_commit.summary, "was reverted (abc123)"
  end

  def test_a_finding_whose_line_ended_error_or_withheld_release_is_summarized_in_words
    ended = finding_of(beyond: "4.0.0", last: "2026-01-02", ended: true)
    error = finding_of(error: "https://example.com answered 503")
    withheld = finding_of(withheld: { "26.4" => "its toolset installs no iOS runtime" })
    quiet = finding_of(beyond: "4.0.0", last: "2026-01-02")

    assert_equal "ended    libffi             3.5.2 (beyond its line: 4.0.0) (its line last released on 2026-01-02) its line has ended, and a person moves the pin to a newer one", ended.summary
    assert_equal "error    libffi             3.5.2 https://example.com answered 503", error.summary
    assert_equal "withheld libffi             3.5.2 held back from 26.4: its toolset installs no iOS runtime", withheld.summary
    refute_includes quiet.summary, "has ended"
  end

  # The command, on a small checkout whose one upstream, "tool", is HELD
  # without its hold, and answers with the release listing +body+.
  def run_main(body, *options, today: Date.new(2026, 11, 20), sources: { "tool" => { "version" => "1.0.4" } })
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "inputs"))
      File.write(File.join(root, "inputs/sources.yml"), YAML.dump(sources))
      File.write(File.join(root, "inputs/upstreams.yml"), YAML.dump("watched" => { "tool" => HELD.except("hold") }, "unwatched" => {}))
      out = StringIO.new
      answers = Answers.new(PinWatch::Upstream.from("tool", HELD).url => body)
      status = PinWatch.main([*options.map { |option| option.is_a?(Proc) ? option.call(root) : option }], fetch: answers, tools: root, today:, out:)
      yield status, out.string, root
    end
  end

  def test_the_command_prints_each_finding_writes_the_report_and_exits_with_the_status_of_the_findings
    body = releases(["v1.0.6", "2026-11-17T16:32:45Z"], ["v1.0.4", "2026-10-20T13:03:13Z"])
    run_main(body, -> (root) { File.join(root, "report.json") }) do |status, out, root|
      assert_equal 3, status
      assert_equal "newer    tool               1.0.4 -> 1.0.6 (since 2026-11-17)\n", out
      assert_equal [{ "name" => "tool", "status" => "newer", "pins" => ["tool"], "ships" => true, "current" => "1.0.4", "newer" => "1.0.6", "since" => "2026-11-17" }],
        JSON.parse(File.read(File.join(root, "report.json")))
    end
  end

  def test_the_command_given_no_report_file_writes_none
    run_main(releases(["v1.0.4", "2026-10-20T13:03:13Z"])) do |status, out, root|
      assert_equal [0, "current  tool               1.0.4\n"], [status, out]
      assert_equal %w[inputs], Dir.children(root)
    end
  end

  def test_the_command_reads_a_calling_repositorys_pins_and_leaves_the_upstreams_it_is_told_to
    body = releases(["v1.0.6", "2026-11-17T16:32:45Z"])
    Dir.mktmpdir do |caller|
      FileUtils.mkdir_p(File.join(caller, "inputs"))
      File.write(File.join(caller, "inputs/sources.yml"), YAML.dump("tool" => { "version" => "1.0.4" }))
      run_main(body, "--caller", caller) do |status, out, _root|
        assert_equal [3, "newer    tool               1.0.4 -> 1.0.6 (since 2026-11-17)\n"], [status, out]
      end
      run_main(body, "--caller", caller, "--leave", "tool") do |status, out, _root|
        assert_equal [0, ""], [status, out]
      end
    end
  end
end
