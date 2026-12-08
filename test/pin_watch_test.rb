# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/loopback_server"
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
  # counts the requests; and, for each URL of +stamps+, the Last-Modified
  # header a HEAD request to it gets.
  class Answers
    attr_reader :asked, :stamped

    def initialize(bodies = {}, stamps = {})
      @bodies = bodies
      @stamps = stamps
      @asked = []
      @stamped = []
    end

    def last_modified(url)
      @stamped << url
      stamp = @stamps.fetch(url)
      raise stamp if stamp.is_a?(Exception)

      stamp
    end

    def call(url)
      @asked << url
      body = @bodies.fetch(url) { File.binread(File.join(ANSWERS, url.sub(%r{\Ahttps://}, "").gsub(/[^A-Za-z0-9.]+/, "_"))) }
      raise body if body.is_a?(Exception)

      body
    end
  end

  def watch(sources, upstreams)
    PinWatch.new(sources:, upstreams: upstreams.map { |name, entry| PinWatch::Upstream.from(name, entry) }, unwatched: {})
  end

  def entry(name)
    YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).fetch("watched").fetch(name)
  end

  def finding(sources, name, upstream = entry(name), answers = Answers.new)
    watch(sources, name => upstream).run(answers).first
  end

  def test_every_component_of_the_pins_is_watched_or_says_why_not
    watch = PinWatch.load(ROOT)
    named = watch.upstreams.flat_map(&:pins) + watch.unwatched.keys

    assert_includes watch.components, "mobile.xcode", "a plain value is a component"
    assert_includes watch.components, "windows-dlls.libz-1.dll", "a mapping of components is not one"
    assert_empty watch.unaccounted, "runtime/upstreams.yml names neither where these are released nor why they are not watched"
    assert_empty named - watch.components, "runtime/upstreams.yml names what runtime/sources.yml does not pin"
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
  # release of its major and reports the next major (runtimes.md,
  # "Keeping the pins current").
  def test_zlib_and_libxcrypt_take_any_release_of_their_major_and_report_the_next_major
    releases = -> (*tags) { JSON.generate(tags.map { |tag| { "tag_name" => tag, "draft" => false, "prerelease" => false } }) }
    url = -> (repository) { "https://api.github.com/repos/#{repository}/releases?per_page=100" }
    zlib = finding({ "musl-ruby" => { "zlib" => { "version" => "1.3.2" } } }, "zlib", entry("zlib"), Answers.new(url.("madler/zlib") => releases.("v2.0", "v1.4", "v1.3.2")))
    xcrypt = finding({ "libxcrypt" => { "version" => "4.4.38" } }, "libxcrypt", entry("libxcrypt"), Answers.new(url.("besser82/libxcrypt") => releases.("v5.0.0", "v4.5.2", "v4.4.38")))

    assert_equal [:newer, "1.4", "2.0"], [zlib.status, zlib.newer, zlib.beyond]
    assert_equal [:newer, "4.5.2", "5.0.0"], [xcrypt.status, xcrypt.newer, xcrypt.beyond]
  end

  def test_a_prerelease_counts_only_for_a_pin_that_is_one
    libyaml = finding({ "mobile" => { "libyaml" => { "version" => "0.2.5" } } }, "libyaml", entry("libyaml").merge("pins" => ["mobile.libyaml"]))
    agp = finding({ "mobile" => { "agp" => "9.4.1" } }, "agp")
    preview = "ruby-4.1.0-preview2\thttps://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0-preview2.tar.gz\tx\n"
    stamps = { "https://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0-preview2.tar.gz" => "Mon, 02 Nov 2026 10:00:00 GMT", "url.tar.gz" => "Mon, 02 Nov 2026 10:00:00 GMT" }
    ruby = -> (version, body) { finding({ "ruby" => { "version" => version } }, "ruby", entry("ruby").merge("pins" => ["ruby"]), Answers.new({ entry("ruby")["page"] => body }, stamps)) }

    assert_equal "0.2.6", libyaml.newer, "GitHub marks 0.2.6-rc.1 a prerelease"
    assert_equal "9.5.2", agp.newer, "9.6.0-alpha05 is a prerelease"
    assert_equal "4.1.0-preview2", ruby.("4.1.0-preview1", preview).newer
    assert_nil ruby.("4.0.0", "ruby-4.0.1\turl.tar.gz\tx\n#{preview}").beyond, "a prerelease does not count for a release"
  end

  def test_versions_are_compared_as_numbers_dates_included
    found = finding({ "mobile" => { "ca-certificates" => { "version" => "cacert-2026-03-19" } } }, "ca-certificates",
      entry("ca-certificates").merge("pins" => ["mobile.ca-certificates"]))
    llvm = finding({ "llvm-readobj" => { "version" => "23.1.4" } }, "llvm-readobj")

    assert_equal ["2026-03-19", "2026-11-05"], [found.current, found.newer]
    assert_equal "23.1.6", llvm.newer, "23.1.10 would be newer still, not older"
  end

  def test_a_listing_names_only_what_its_pattern_takes
    stable = '<remotePackage path="ndk;30.0.1"><channelRef ref="channel-0"/></remotePackage>'
    beta = '<remotePackage path="ndk;31.0.1"><channelRef ref="channel-1"/></remotePackage>'
    found = finding({ "mobile" => { "ndk" => { "revision" => "29.0.1" } } }, "ndk", entry("ndk"),
      Answers.new(entry("ndk")["page"] => "#{beta}\n#{stable}\n"))
    # rv-ruby, the Mac's Ruby until 2026-11-22, as runtime/upstreams.yml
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
    upstreams = %w[libxcrypt rcedit nsis].to_h { |name| [name, entry(name)] }
    answers = Answers.new(PinWatch::Upstream.from("libxcrypt", entry("libxcrypt")).url => PinWatch::Error.new("answered 503"),
      entry("nsis")["page"] => "<rss>nothing</rss>")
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

  RUBY_PREVIEW2 = "https://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0-preview2.tar.gz"

  # Ruby's index dates nothing, so a release of Ruby is dated by the
  # Last-Modified header of its tarball on cache.ruby-lang.org, as
  # releases.md, "The day Ruby 4.1.0 appears", dates other projects.
  def held_ruby(today, stamp = "Mon, 02 Nov 2026 10:00:00 GMT")
    index = "ruby-4.1.0-preview2\t#{RUBY_PREVIEW2}\tsha1\nruby-4.1.0-preview1\t#{RUBY_PREVIEW2.sub('2', '1')}\tsha1\n"
    answers = Answers.new({ entry("ruby")["page"] => index }, RUBY_PREVIEW2 => stamp)
    [watch({ "ruby" => { "version" => "4.1.0-preview1" } }, "ruby" => entry("ruby").merge("pins" => ["ruby"])).run(answers, today:).first, answers]
  end

  def test_a_held_preview_of_ruby_is_dated_by_its_tarball_and_is_overdue_after_the_held_days
    day = Date.new(2026, 11, 2)
    held, answers = held_ruby(day + 10)
    overdue, = held_ruby(day + PinWatch::HELD_DAYS + 1)

    assert_equal [:held, "4.1.0-preview2", "2026-11-02"], [held.status, held.newer, held.since]
    assert_equal [RUBY_PREVIEW2], answers.stamped, "one HEAD request, to the tarball the index gives"
    assert_equal :held, held_ruby(day + PinWatch::HELD_DAYS).first.status
    assert_equal [:overdue, 1], [overdue.status, PinWatch.exit_status([overdue])]
  end

  def test_a_tarball_the_watch_cannot_date_fails_the_watch
    missing = held_ruby(Date.new(2026, 11, 3), PinWatch::Error.new("#{RUBY_PREVIEW2} sent no Last-Modified")).first

    assert_equal [:error, "#{RUBY_PREVIEW2} sent no Last-Modified"], [missing.status, missing.error]
    assert_equal 1, PinWatch.exit_status([missing])
  end

  def test_the_fetch_dates_a_file_by_a_head_request_for_its_last_modified
    server = LoopbackServer.new("/moved" => [302, { "Location" => "/file" }, ""], "/file" => [200, { "Last-Modified" => "Mon, 02 Nov 2026 10:00:00 GMT" }, "bytes"],
      "/bare" => [200, {}, "bytes"], "/gone" => [404, {}, "no"])
    fetch = PinWatch::Fetch.new(timeout: 5)

    assert_equal "Mon, 02 Nov 2026 10:00:00 GMT", fetch.last_modified(server.url("/moved"))
    assert_equal ["HEAD /moved", "HEAD /file"], server.calls
    assert_equal "#{server.url('/bare')} sent no Last-Modified", assert_raises(PinWatch::Error) { fetch.last_modified(server.url("/bare")) }.message
    assert_equal "#{server.url('/gone')} answered 404", assert_raises(PinWatch::Error) { fetch.last_modified(server.url("/gone")) }.message
  ensure
    server&.stop
  end

  # What the watch finds for +name+'s pin at +pin+ on +today+, from the
  # first page of its releases as GitHub listed it on 2026-11-22, with the
  # day each was published, saved as dated_OWNER_REPOSITORY_releases.
  def dated(name, pin, today)
    upstream = entry(name).merge("pins" => ["tool"])
    url = PinWatch::Upstream.from(name, upstream).url
    body = File.read(File.join(ANSWERS, "dated_#{url[%r{repos/([^/]+/[^/]+)/}, 1].tr('/', '_')}_releases"))
    watch({ "tool" => { "version" => pin } }, name => upstream).run(Answers.new(url => body), today:).first
  end

  # The watch cannot read when an upstream stops a line, so it reads the
  # days the upstream released on (runtimes.md, "A line that has ended").
  # OpenSSL never went more than 118 days between releases on the page,
  # so the floor of 180 days holds: 3.3's last release, 3.3.7, came out
  # on 2026-04-07, and newer lines released four times before 2026-10-04.
  # RubyInstaller once went 269 days with none, so a line of Ruby's is
  # called ended only after 1.5 times that.
  def test_a_line_has_ended_once_newer_lines_have_released_three_times_since_its_last_and_it_is_quieter_than_its_upstream_ever_was
    before = dated("openssl", "3.3.7", Date.new(2026, 10, 4))

    assert_equal [:beyond, "2026-04-07"], [before.status, before.last], "180 days after its last release, and not more"
    assert_equal :ended, dated("openssl", "3.3.7", Date.new(2026, 10, 5)).status
    assert_equal :beyond, dated("rubyinstaller", "3.1.7", Date.new(2026, 5, 3)).status, "3.1.7 came out on 2025-03-26"
    assert_equal :ended, dated("rubyinstaller", "3.1.7", Date.new(2026, 5, 4)).status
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

  # Ruby's index dates nothing, so the watch cannot tell when a line of
  # it has ended, and reports only what is beyond.
  def test_an_upstream_that_dates_nothing_never_ends_a_line
    body = "ruby-4.1.0\thttps://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0.tar.gz\tx\nruby-4.0.0\turl.tar.gz\tx\n"
    found = watch({ "ruby" => { "version" => "4.0.0" } }, "ruby" => entry("ruby").merge("pins" => ["ruby"]))
      .run(Answers.new(entry("ruby")["page"] => body), today: Date.new(2036, 1, 1)).first

    assert_equal [:beyond, nil, "4.1.0"], [found.status, found.last, found.beyond]
  end

  def test_every_line_that_ships_is_dated_by_an_upstream_with_a_line_whose_releases_github_dates
    upstreams = PinWatch.load(ROOT).upstreams.select(&:line)
    dated = upstreams.select(&:github?).flat_map(&:pins)
    undated = upstreams.select(&:ships).reject { |upstream| upstream.github? || upstream.pins.intersect?(dated) }

    assert_empty undated.map(&:name), "the end of a line nothing dates would pass unheard"
  end

  # An upstream that publishes each build of a release as RELEASE-N, as
  # jdx/ruby publishes each build of a Ruby, and marks a preview's builds
  # as prereleases, as jdx/ruby does: a new release is held for a person,
  # and a newer build of the pinned release is not.
  REBUILT = {
    "pins" => ["tool"],
    "github" => "example/tool",
    "tag" => '\A(?<version>\d+\.\d+\.\d+(?:-preview\d+)?-\d+)\z',
    "rebuild" => '\A(?<of>.+)-\d+\z',
    "hold" => "A new release is planned work.",
  }.freeze

  def rebuilt(pin, *tags, pages: nil)
    listed = tags.map { |tag, published = nil| { "tag_name" => tag, "draft" => false, "prerelease" => tag.include?("preview"), "published_at" => published } }
    url = PinWatch::Upstream.from("tool", REBUILT).url
    bodies = pages ? pages.call(url, listed) : { url => JSON.generate(listed) }
    answers = Answers.new(bodies)
    [watch({ "tool" => { "version" => pin } }, "tool" => REBUILT).run(answers, today: Date.new(2026, 12, 31)).first, answers]
  end

  def test_a_newer_build_of_the_pinned_release_is_the_next_version_and_a_new_release_stays_held
    both, = rebuilt("4.1.0-preview1-1", ["4.1.0-preview2-1"], ["4.1.0-preview1-2"], ["4.1.0-preview1-1"])
    release, = rebuilt("4.1.0-1", ["4.1.1-1", "2026-11-03T00:00:00Z"], ["4.1.0-1"])
    preview, = rebuilt("4.1.0-preview1-1", ["4.1.0-preview2-1", "2026-11-03T00:00:00Z"], ["4.1.0-preview1-1"])

    assert_equal [:newer, "4.1.0-preview1-2", nil], [both.status, both.newer, both.held], "a build of the pinned release moves with no person"
    assert_equal [:overdue, "4.1.1-1"], [release.status, release.newer], "a new release is held, and calls a person once overdue"
    assert_equal [:overdue, "4.1.0-preview2-1"], [preview.status, preview.newer], "a prerelease GitHub marks counts for a pin that is one"
  end

  # runtimes.md, "The watch": releases GitHub marks as prereleases are
  # left out unless the pin is a prerelease too.
  def test_a_github_prerelease_counts_when_the_pin_is_a_prerelease_and_not_when_it_is_a_release
    tool = HELD.except("hold").merge("tag" => '\Av(?<version>\d+\.\d+\.\d+(?:-rc\d+)?)\z')
    url = PinWatch::Upstream.from("tool", tool).url
    body = JSON.generate([["v1.1.0-rc1", true], ["v1.0.0-rc2", true], ["v1.0.0-rc1", true], ["v1.0.0", false]].map do |tag, pre|
      { "tag_name" => tag, "draft" => false, "prerelease" => pre }
    end)
    found = -> (pin) { watch({ "tool" => { "version" => pin } }, "tool" => tool).run(Answers.new(url => body)).first }

    assert_equal [:newer, "1.1.0-rc1"], [found.("1.0.0-rc1").status, found.("1.0.0-rc1").newer], "a prerelease pin takes the newest prerelease"
    assert_equal [:current, nil], [found.("1.0.0").status, found.("1.0.0").newer], "a release pin takes no prerelease"
  end

  # jdx/ruby's releases, as runtime/upstreams.yml watched them while the
  # glibc runtimes took its Ruby: a later build of the pinned preview,
  # marked a prerelease as jdx/ruby marks it, is newer; the release
  # VERSION it publishes again with every build is not a version; a new
  # Ruby is held.
  JDX_RUBY = {
    "pins" => ["ruby"],
    "field" => "jdx_release",
    "github" => "jdx/ruby",
    "tag" => "\\A(?<version>\\d+\\.\\d+\\.\\d+(?:-(?:preview|rc)\\d+)?-\\d+)\\z",
    "rebuild" => "\\A(?<of>.+)-\\d+\\z",
    "line" => 2,
    "hold" => "A new Ruby from jdx/ruby is a move of Ruby.",
  }.freeze

  def test_jdx_rubys_later_build_of_the_pinned_ruby_is_newer_and_its_next_ruby_is_held
    url = PinWatch::Upstream.from("jdx-ruby", JDX_RUBY).url
    listing = lambda do |*tags|
      Answers.new(url => JSON.generate(tags.map { |tag| { "tag_name" => tag, "draft" => false, "prerelease" => tag.include?("preview") } }))
    end
    sources = { "ruby" => { "jdx_release" => "4.1.0-preview1-1" } }
    later = finding(sources, "jdx-ruby", JDX_RUBY, listing.("4.1.0-preview1", "4.1.0-preview1-2", "4.1.0-preview1-1", "4.0.10-1"))
    release = finding({ "ruby" => { "jdx_release" => "4.1.0-1" } }, "jdx-ruby", JDX_RUBY, listing.("4.1.1", "4.1.1-1", "4.1.0-1"))

    assert_equal [:newer, "4.1.0-preview1-2", nil], [later.status, later.newer, later.held]
    assert_equal [:held, "4.1.1-1"], [release.status, release.newer]
  end

  # A rebuild of many releases at once can list a hundred builds of other
  # releases above the pin's, so every page of such an upstream's
  # releases is read, until one lists fewer than a page holds.
  def test_every_page_of_an_upstream_with_rebuilds_is_read
    pages = lambda do |url, listed|
      others = (1..100).map { |n| { "tag_name" => "3.#{n}.0-1", "draft" => false, "prerelease" => false } }
      { url => JSON.generate(others), "#{url}&page=2" => JSON.generate(listed) }
    end
    found, answers = rebuilt("4.0.10-1", ["4.0.10-2"], ["4.0.10-1"], pages:)

    assert_equal "4.0.10-2", found.newer
    assert_equal ["https://api.github.com/repos/example/tool/releases?per_page=100", "https://api.github.com/repos/example/tool/releases?per_page=100&page=2"], answers.asked
  end

  # A move the build cop reverted turned trunk red at that release, and
  # moving to it again would only turn trunk red again; a newer release
  # may hold the fix.
  def test_a_pin_is_held_back_from_the_release_a_reverted_move_took_it_to_and_from_no_newer_one
    sources = { "mobile" => { "openssl" => { "version" => "3.6.4" } }, "musl-ruby" => { "openssl" => { "version" => "3.6.4" } } }
    hold = -> (version) { { "version" => version, "run" => "https://github.com/setdef/Fledge/actions/runs/1" } }
    watched = -> (reverted) { PinWatch.new(sources:, upstreams: [PinWatch::Upstream.from("openssl", entry("openssl"), reverted)], unwatched: {}).run(Answers.new).first }

    held = watched.(hold.("3.6.5"))
    cleared = watched.(hold.("3.6.4.1"))

    assert_equal [:reverted, "3.6.5", hold.("3.6.5")], [held.status, held.newer, held.to_h["reverted"]]
    assert_equal [:newer, nil], [cleared.status, cleared.reverted]
    assert_equal 0, PinWatch.exit_status([held]), "the hold's issue calls a person, not the watch's failure"
  end

  def test_the_watch_reads_each_hold_from_the_reverted_list
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "runtime"))
      FileUtils.cp(File.join(ROOT, "runtime/sources.yml"), File.join(root, "runtime"))
      text = File.read(File.join(ROOT, "runtime/upstreams.yml")).sub(/^reverted:.*\z/m, "")
      File.write(File.join(root, "runtime/upstreams.yml"), "#{text}reverted:\n  libffi: {version: 9.9.9, run: https://example.com/1}\n")
      upstreams = PinWatch.load(root).upstreams.to_h { |upstream| [upstream.name, upstream.reverted] }

      assert_equal({ "version" => "9.9.9", "run" => "https://example.com/1" }, upstreams.fetch("libffi"))
      assert_nil upstreams.fetch("zlib")
    end
  end

  # Ruby's index of master's snapshot dates it 2026-12-07, and the
  # pre-release that keeps a snapshot is named for 20261207.
  def test_a_snapshot_is_behind_once_the_index_names_a_later_day
    snapshot = {
"pins" => ["musl-ruby.ruby"],
"field" => "url",
"current" => "inputs-ruby-master-(?<version>\\d{8})-",
"snapshot" => "https://cache.ruby-lang.org/pub/ruby/snapshot/snapshot-master.json",
}
    pinned = -> (day) { { "musl-ruby" => { "ruby" => { "url" => "https://github.com/setdef/Fledge/releases/download/inputs-ruby-master-#{day}-9edafa91ca/snapshot-master.tar.gz" } } } }
    index = { snapshot.fetch("snapshot") => '[{"date":"2026-12-07","filename":{"gz":"snapshot-master.tar.gz"}}]' }

    behind = finding(pinned.("20261130"), "ruby-master", snapshot, Answers.new(index))
    current = finding(pinned.("20261207"), "ruby-master", snapshot, Answers.new(index))

    assert_equal [:newer, "20261130", "20261207"], [behind.status, behind.current, behind.newer]
    assert_equal :current, current.status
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

  def alpine(version, x86_64:, aarch64: x86_64, community: {})
    sources = { "alpine-packages" => { "glib" => version } }
    entries = { "alpine-packages" => entry("alpine-packages") }
    upstreams = PinWatch.watched(entries, sources).map { |name, upstream| PinWatch::Upstream.from(name, upstream) }
    bodies = { "x86_64" => x86_64, "aarch64" => aarch64 }.flat_map do |arch, served|
      %w[main community].map do |repository|
        url = "https://dl-cdn.alpinelinux.org/alpine/v3.24/#{repository}/#{arch}/APKINDEX.tar.gz"
        [url, apkindex((repository == "main") ? { "glib" => served }.compact : community)]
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

  def test_every_package_alpine_packages_sh_installs_is_pinned_and_every_pin_is_installed
    script = File.read(File.join(ROOT, ".github/scripts/alpine-packages.sh"))
    installed = script.scan(/^\s+\w+\) names="([^"]*)"/).flatten.flat_map(&:split).uniq
    pinned = YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml")).fetch("alpine-packages").keys

    refute_empty installed
    assert_equal pinned.sort, installed.sort
  end

  def test_every_held_pin_is_dated_by_github_by_its_tarball_or_by_a_held_upstream_that_is
    upstreams = PinWatch.load(ROOT).upstreams
    dated = upstreams.select { |upstream| upstream.hold && (upstream.github? || upstream.modified) }.flat_map(&:pins)
    undated = upstreams.select(&:hold).reject { |upstream| upstream.github? || upstream.modified || upstream.pins.intersect?(dated) }

    assert_empty undated.map(&:name), "a held pin nothing dates could stay behind for ever and never call a person"
  end
end
