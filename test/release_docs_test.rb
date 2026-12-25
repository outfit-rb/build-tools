# frozen_string_literal: true

require "rubygems/package"
require "stringio"
require "tmpdir"
require "zlib"
require_relative "test_helper"
require_relative "../tasks/release_docs"

# The docs name a ruby's files by its version of Ruby and show what it
# prints, so they show each newest release of the repositories that
# publish rubies: its file names, its tag, and its rubies' description,
# platform, OpenSSL, and ABI, each read from the ruby's archive.
class ReleaseDocsTest < Minitest::Test
  RELEASES = "outfit-rb/builds"
  MASTER = "outfit-rb/builds-dev"
  WORDS = %w[macos x86_64_windows x86_64_linux].freeze

  # Stands in for GitHubAPI: one repository's releases, newest first.
  class Repository
    attr_reader :asked

    def initialize(releases)
      @releases = releases
      @asked = 0
    end

    def get(path, **query)
      raise "asked #{path} #{query}" unless path == "releases" && query == { per_page: ReleaseDocs::RECENT }

      @asked += 1
      @releases
    end
  end

  # Stands in for DownloadCache: hands back the archive the test made
  # for each URL, if the SHA-256 is the one GitHub recorded.
  class Cache
    attr_reader :fetched

    def initialize(archives)
      @archives = archives
      @fetched = []
    end

    def fetch(url, sha256)
      path, digest = @archives.fetch(url)
      raise Outfit::Error, "#{url} has another SHA-256" unless sha256 == digest

      @fetched << File.basename(url)
      path
    end
  end

  # The facts of one ruby, which #archive packs as its archive holds them.
  Built = Data.define(:word, :description, :platform, :abi, :openssl)

  PREVIEW = <<~MARKDOWN
    Download [the newest release](https://github.com/outfit-rb/builds/releases/latest).

    ```console
    % curl -LO https://github.com/outfit-rb/builds/releases/latest/download/ruby-5.0.0-preview2.macos.tar.gz
    % tar -xzf ruby-5.0.0-preview2.macos.tar.gz
    % ruby-macos/bin/ruby -v
    ruby 5.0.0preview2 (2026-12-08 master 30054fe83a) +PRISM [arm64-darwin25]
    % ruby-macos/bin/ruby -ropenssl -e 'puts "Ruby \#{RUBY_VERSION}, with \#{OpenSSL::OPENSSL_LIBRARY_VERSION}"'
    Ruby 5.0.0, with OpenSSL 3.9.1 1 Dec 2030
    ```

    ```console
    PS> .\\ruby-x86_64_windows\\bin\\ruby -v
    ruby 5.0.0preview2 (2026-12-08 master 30054fe83a) +PRISM [x64-mingw-ucrt]
    ```

    ```text
    https://github.com/outfit-rb/builds/releases/download/v0.2.2/ruby-5.0.0-preview2.x86_64_linux.tar.gz
    ruby-5.0.0-preview2.x86_64_linux_optin.sources.tar.gz
    ```

    ```toml
    ruby = "5.0.0-preview2"
    precompiled_url = "https://github.com/outfit-rb/builds/releases/download/v0.2.2/ruby-{version}.{platform}_optin.tar.gz"
    ```

    | `RUBY_DESCRIPTION` | such as `ruby 5.0.0preview2 (2026-12-08 master 30054fe83a)` |
    | `lib/ruby/ABI/etc/ssl/cert.pem` | as in `lib/ruby/5.0.0+3/etc/ssl/cert.pem`, and `include/ruby-5.0.0+3` |

    Once a release has rubies of Ruby 5.0.1 after 5.0.0, the newest release no longer has Ruby 5.0.0.
  MARKDOWN

  MASTER_PAGE = <<~MARKDOWN
    ```console
    $ curl -LO https://github.com/outfit-rb/builds-dev/releases/download/v0.2.2/ruby-5.0.0-dev.x86_64_linux.tar.gz
    $ ruby-x86_64_linux/bin/ruby -v
    ruby 5.0.0dev (2026-12-12 master 3fb5fcee16) +PRISM [x86_64-linux]
    ```
  MARKDOWN

  def setup
    @folder = Dir.mktmpdir
    @archives = {}
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  def test_the_docs_show_the_files_tag_and_output_of_the_newest_release
    releases = Repository.new([release(RELEASES, "v0.2.3", "5.0.0-preview2", description: "ruby 5.0.0preview2 (2026-12-08 master 30054fe83a)", darwin: 26, openssl: "OpenSSL 3.9.2 9 Dec 2030")])
    page = page("page.md", PREVIEW)

    shown = docs(releases).update([page])

    assert_equal ["outfit-rb/builds v0.2.3, Ruby 5.0.0-preview2"], shown
    assert_equal PREVIEW.gsub("v0.2.2", "v0.2.3").gsub("arm64-darwin25", "arm64-darwin26").gsub("3.9.1 1 Dec", "3.9.2 9 Dec"), File.read(page)
  end

  def test_a_release_of_a_newer_ruby_takes_each_version_its_files_and_output_show
    releases = Repository.new([release(RELEASES, "v0.3.0", "5.0.0", description: "ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e)", abi: "5.0.0")])
    page = page("page.md", PREVIEW)

    docs(releases).update([page])

    assert_equal <<~MARKDOWN, File.read(page)
      Download [the newest release](https://github.com/outfit-rb/builds/releases/latest).

      ```console
      % curl -LO https://github.com/outfit-rb/builds/releases/latest/download/ruby-5.0.0.macos.tar.gz
      % tar -xzf ruby-5.0.0.macos.tar.gz
      % ruby-macos/bin/ruby -v
      ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e) +PRISM [arm64-darwin25]
      % ruby-macos/bin/ruby -ropenssl -e 'puts "Ruby \#{RUBY_VERSION}, with \#{OpenSSL::OPENSSL_LIBRARY_VERSION}"'
      Ruby 5.0.0, with OpenSSL 3.9.1 1 Dec 2030
      ```

      ```console
      PS> .\\ruby-x86_64_windows\\bin\\ruby -v
      ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e) +PRISM [x64-mingw-ucrt]
      ```

      ```text
      https://github.com/outfit-rb/builds/releases/download/v0.3.0/ruby-5.0.0.x86_64_linux.tar.gz
      ruby-5.0.0.x86_64_linux_optin.sources.tar.gz
      ```

      ```toml
      ruby = "5.0.0"
      precompiled_url = "https://github.com/outfit-rb/builds/releases/download/v0.3.0/ruby-{version}.{platform}_optin.tar.gz"
      ```

      | `RUBY_DESCRIPTION` | such as `ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e)` |
      | `lib/ruby/ABI/etc/ssl/cert.pem` | as in `lib/ruby/5.0.0/etc/ssl/cert.pem`, and `include/ruby-5.0.0` |

      Once a release has rubies of Ruby 5.0.1 after 5.0.0, the newest release no longer has Ruby 5.0.0.
    MARKDOWN
  end

  def test_the_next_release_of_ruby_takes_the_place_of_one_without_a_preview
    first = Repository.new([release(RELEASES, "v0.3.0", "5.0.0", description: "ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e)", abi: "5.0.0")])
    page = page("page.md", PREVIEW)
    docs(first).update([page])
    second = Repository.new([release(RELEASES, "v0.4.0", "5.0.1", description: "ruby 5.0.1 (2027-03-01 revision 0f9e8d7c6b)", abi: "5.0.0")])

    docs(second).update([page])

    text = File.read(page)

    assert_includes text, "releases/latest/download/ruby-5.0.1.macos.tar.gz"
    assert_includes text, "ruby 5.0.1 (2027-03-01 revision 0f9e8d7c6b) +PRISM [x64-mingw-ucrt]"
    assert_includes text, "Ruby 5.0.1, with OpenSSL"
    assert_includes text, %(ruby = "5.0.1")
    assert_includes text, "Once a release has rubies of Ruby 5.0.1 after 5.0.0, the newest release no longer has Ruby 5.0.0."
  end

  def test_a_version_of_rubys_master_takes_the_master_repositorys_release
    releases = Repository.new([release(RELEASES, "v0.2.3", "5.0.0-preview2")])
    master = Repository.new([release(MASTER, "v0.2.3", "5.0.0-dev", description: "ruby 5.0.0dev (2026-12-13 master 0a1b2c3d4e)")])
    page = page("page.md", MASTER_PAGE)

    shown = docs(releases, master).update([page])

    assert_equal ["outfit-rb/builds-dev v0.2.3, Ruby 5.0.0-dev"], shown
    assert_equal 0, releases.asked
    assert_equal MASTER_PAGE.sub("v0.2.2", "v0.2.3").sub("2026-12-12 master 3fb5fcee16", "2026-12-13 master 0a1b2c3d4e"), File.read(page)
  end

  def test_a_release_of_master_that_lacks_a_ruby_the_docs_download_is_passed_over
    master = Repository.new([
      release(MASTER, "v0.2.4", "5.1.0-dev", words: %w[macos x86_64_windows]),
      release(MASTER, "v0.2.3", "5.0.0-dev", description: "ruby 5.0.0dev (2026-12-13 master 0a1b2c3d4e)"),
    ])
    page = page("page.md", MASTER_PAGE)

    assert_equal ["outfit-rb/builds-dev v0.2.3, Ruby 5.0.0-dev"], docs(Repository.new([]), master).update([page])
  end

  def test_drafts_and_prereleases_are_passed_over
    master = Repository.new([
      release(MASTER, "v0.2.5", "5.1.0-dev").merge("draft" => true),
      release(MASTER, "v0.2.4", "5.1.0-dev").merge("prerelease" => true),
      release(MASTER, "v0.2.3", "5.0.0-dev"),
    ])
    page = page("page.md", MASTER_PAGE)

    assert_equal ["outfit-rb/builds-dev v0.2.3, Ruby 5.0.0-dev"], docs(Repository.new([]), master).update([page])
  end

  def test_docs_that_show_the_newest_release_already_download_nothing
    master = Repository.new([release(MASTER, "v0.2.2", "5.0.0-dev")])
    page = page("page.md", MASTER_PAGE)
    cache = Cache.new(@archives)

    assert_empty docs(Repository.new([]), master, cache:).update([page])
    assert_empty cache.fetched
    assert_equal MASTER_PAGE, File.read(page)
  end

  def test_a_page_of_a_release_the_docs_show_already_stays_as_it_is
    text = <<~MARKDOWN
      https://github.com/outfit-rb/builds/releases/download/v0.2.2/ruby-{version}.{platform}.tar.gz
      ruby = "5.0.0-preview2"
      `include/ruby-5.0.0+3`, OpenSSL 3.9.1 1 Dec 2030
    MARKDOWN
    page = page("page.md", text)

    assert_empty docs(Repository.new([release(RELEASES, "v0.2.2", "5.0.0")])).update([page])
    assert_equal text, File.read(page)
  end

  def test_only_the_rubies_whose_facts_the_docs_show_are_downloaded
    releases = Repository.new([release(RELEASES, "v0.2.3", "5.0.0-preview2")])
    cache = Cache.new(@archives)

    docs(releases, cache:).update([page("page.md", PREVIEW)])

    assert_equal %w[ruby-5.0.0-preview2.x86_64_linux.tar.gz ruby-5.0.0-preview2.macos.tar.gz ruby-5.0.0-preview2.x86_64_windows.tar.gz], cache.fetched
  end

  def test_no_recent_release_that_holds_every_file_the_docs_name_is_an_error
    master = Repository.new([release(MASTER, "v0.2.4", "5.1.0-dev", words: %w[macos])])

    error = assert_raises(ReleaseDocs::Error) { docs(Repository.new([]), master).update([page("page.md", MASTER_PAGE)]) }
    assert_equal "none of the 14 newest releases of outfit-rb/builds-dev holds a ruby and every file the docs name: x86_64_linux.tar.gz", error.message
  end

  def test_a_platform_no_release_names_is_an_error
    page = page("page.md", "ruby 5.0.0preview2 (2026-12-08 master 30054fe83a) +PRISM [riscv64-linux]\n")

    error = assert_raises(ReleaseDocs::Error) { docs(Repository.new([])).update([page]) }
    assert_equal "the docs show a ruby of riscv64-linux, a platform no release names", error.message
  end

  def test_an_archive_without_a_sha256_on_github_is_never_read
    json = release(RELEASES, "v0.2.3", "5.0.0-preview2")
    json["assets"].each { |asset| asset.delete("digest") }

    error = assert_raises(ReleaseDocs::Error) { docs(Repository.new([json])).update([page("page.md", PREVIEW)]) }
    assert_match(/\AGitHub records no SHA-256 of .+x86_64_linux\.tar\.gz to check it against\z/, error.message)
  end

  def test_an_archive_that_lacks_a_fact_is_an_error
    path = File.join(@folder, "ruby-5.0.0.x86_64_linux.tar.gz")
    pack(path, "ruby-x86_64_linux/RUBY_DESCRIPTION" => "ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e)\n")

    error = assert_raises(ReleaseDocs::Error) { ReleaseDocs::Ruby.read(path) }
    assert_equal "ruby-5.0.0.x86_64_linux.tar.gz holds no platform or abi or openssl", error.message
  end

  def test_a_windows_rubys_description_loses_its_crlf
    built = Built.new(word: "x86_64_windows", description: "ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e)\r\n", platform: "x64-mingw-ucrt", abi: "5.0.0", openssl: "OpenSSL 3.9.1 1 Dec 2030")

    assert_equal "ruby 5.0.0 (2026-12-25 revision 8a1b2c3d4e)", ReleaseDocs::Ruby.read(archive(built)).description
  end

  def test_a_release_with_no_ruby_holds_nothing
    refute ReleaseDocs::Release.from("tag_name" => "v1.0.0", "assets" => [{ "name" => "SHA256SUMS", "browser_download_url" => "https://example.com/SHA256SUMS" }]).holds?([])
  end

  def test_the_command_rewrites_every_markdown_file_of_each_folder_and_writes_the_message
    releases = Repository.new([release(RELEASES, "v0.2.3", "5.0.0-preview2")])
    master = Repository.new([release(MASTER, "v0.2.2", "5.0.0-dev")])
    page("docs/how-to/page.md", PREVIEW)
    page("profile/README.md", MASTER_PAGE)
    message = File.join(@folder, "message.txt")
    err = StringIO.new
    asked = []
    api = -> (name) { asked << name and { RELEASES => releases, MASTER => master }.fetch(name, nil) }

    status = ReleaseDocs.main(["--message", message, RELEASES, MASTER, File.join(@folder, "docs"), File.join(@folder, "profile")], stdin: StringIO.new("token\n"), err:, cache: Cache.new(@archives), api:)

    assert_equal 0, status
    assert_equal [RELEASES, MASTER, ReleaseDocs::TOOLS], asked
    assert_includes File.read(File.join(@folder, "docs/how-to/page.md")), "releases/download/v0.2.3/"
    assert_equal <<~MESSAGE, File.read(message)
      docs: show the rubies of the newest releases

      The docs' download links, file names, example output, and lists of
      what the rubies fail, skip, or lack show these releases, the newest
      that hold every ruby the docs name:

      - outfit-rb/builds v0.2.3, Ruby 5.0.0-preview2
    MESSAGE
    assert_equal ["Reading the newest releases of outfit-rb/builds", "Reading the newest releases of outfit-rb/builds-dev", "outfit-rb/builds v0.2.3, Ruby 5.0.0-preview2"], err.string.lines(chomp: true)
  end

  def test_the_command_writes_no_message_when_the_docs_show_the_newest_releases
    master = Repository.new([release(MASTER, "v0.2.2", "5.0.0-dev")])
    page("docs/page.md", MASTER_PAGE)
    message = File.join(@folder, "message.txt")
    err = StringIO.new

    assert_equal 0, ReleaseDocs.main(["--message", message, RELEASES, MASTER, File.join(@folder, "docs")], stdin: StringIO.new(""), err:, api: -> (name) { { MASTER => master }.fetch(name, nil) })
    refute_path_exists message
    assert_equal "The docs show the newest releases already", err.string.lines(chomp: true).last
  end

  def test_the_command_asks_nothing_of_github_for_docs_that_show_no_release
    [" token\n", ""].each do |input|
      err = StringIO.new

      assert_equal 0, ReleaseDocs.main(["--message", File.join(@folder, "message.txt"), RELEASES, MASTER, @folder], stdin: StringIO.new(input), err:)
      assert_equal ["The docs show the newest releases already"], err.string.lines(chomp: true)
    end
  end

  def test_the_command_says_why_the_docs_cant_show_the_newest_releases
    page("docs/page.md", MASTER_PAGE)
    err = StringIO.new

    status = ReleaseDocs.main(["--message", File.join(@folder, "m"), RELEASES, MASTER, File.join(@folder, "docs")], stdin: StringIO.new(""), err:, api: -> (_name) { Repository.new([]) })

    assert_equal 1, status
    assert_equal "ReleaseDocs: none of the 14 newest releases of outfit-rb/builds-dev holds a ruby and every file the docs name: x86_64_linux.tar.gz", err.string.lines(chomp: true).last
  end

  def test_the_command_takes_a_message_file_two_repositories_and_a_folder
    err = StringIO.new

    assert_equal 2, ReleaseDocs.main([RELEASES, MASTER, "docs"], stdin: StringIO.new(""), err:)
    assert_equal "usage: ReleaseDocs.main([--message FILE [--page PAGE] RELEASES MASTER FOLDER...]), with the token on standard input\n", err.string
  end

  private def docs(releases, master = Repository.new([]), cache: Cache.new(@archives))
    ReleaseDocs.new(releases: ReleaseDocs::Repository.new(name: RELEASES, github: releases), master: ReleaseDocs::Repository.new(name: MASTER, github: master), tools: nil, cache:, out: StringIO.new)
  end

  private def page(name, text)
    path = File.join(@folder, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
    path
  end

  # GitHub's description of a release of +repository+ tagged +tag+, of
  # rubies of Ruby +version+, for each of +words+, with an archive that
  # #archive packed for each, which the release's assets give by URL
  # and SHA-256.
  private def release(repository, tag, version, words: WORDS, description: "ruby 5.0.0preview2 (2026-12-08 master 30054fe83a)", darwin: 25, abi: "5.0.0+3", openssl: "OpenSSL 3.9.1 1 Dec 2030")
    platforms = { "macos" => "arm64-darwin#{darwin}", "x86_64_windows" => "x64-mingw-ucrt", "x86_64_linux" => "x86_64-linux" }
    assets = words.flat_map do |word|
      path = archive(Built.new(word:, description: "#{description}\n", platform: platforms.fetch(word), abi:, openssl:))
      url = "https://github.com/#{repository}/releases/download/#{tag}/ruby-#{version}.#{word}.tar.gz"
      digest = Digest::SHA256.file(path).hexdigest
      @archives[url] = [path, digest]
      others = %w[_optin.sources.tar.gz .notices.txt].map { |rest| { "name" => "ruby-#{version}.#{word}#{rest}", "browser_download_url" => "#{url}#{rest}" } }
      [{ "name" => File.basename(url), "browser_download_url" => url, "digest" => "sha256:#{digest}" }, *others]
    end
    { "tag_name" => tag, "draft" => false, "prerelease" => false, "assets" => assets }
  end

  private def archive(built)
    path = File.join(@folder, "archives", "#{built.word}-#{Digest::SHA256.hexdigest(built.to_h.to_s)}.tar.gz")
    pack(path, {
      "ruby-#{built.word}/RUBY_DESCRIPTION" => built.description,
      "ruby-#{built.word}/lib/ruby/#{built.abi}/#{built.platform}/rbconfig.rb" => "# rbconfig\n",
      "ruby-#{built.word}/lib/ruby/#{built.abi}/rubygems/target_rbconfig.rb" => "# not this\n",
      "ruby-#{built.word}/include/openssl/opensslv.h" => %(# define OPENSSL_VERSION_STR "3"\n# define OPENSSL_VERSION_TEXT "#{built.openssl}"\n),
    })
  end

  private def pack(path, files)
    FileUtils.mkdir_p(File.dirname(path))
    Zlib::GzipWriter.open(path) do |gzip|
      Gem::Package::TarWriter.new(gzip) do |tar|
        files.each { |name, content| tar.add_file_simple(name, 0o644, content.bytesize) { |io| io.write(content) } }
      end
    end
    path
  end
end
