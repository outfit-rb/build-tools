# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "rbconfig"

class RubyBuilder
  # What a build is built from, as a digest per input, so that what it
  # left is reused only when nothing it is built from has changed. A
  # ruby's inputs are the pins (inputs/sources.yml), the rest of
  # inputs/ (the notices, the license records, and OpenSSL's
  # configuration), Outfit's patches to Ruby's source and to OpenSSL's and
  # the code that applies them (the patches submodule), the build tasks and the parts of
  # lib/ they use, the platform, the computer that builds, and
  # the toolchain's versions. No version of Outfit's is among them:
  # nothing a ruby holds names one.
  class Key
    # The files of each input of a ruby, as globs under the
    # repository's root.
    INPUTS = {
      "pins" => %w[inputs/sources.yml],
      "inputs" => %w[inputs/**/*],
      "patches" => %w[patches/lib/series.rb patches/*/series.yml patches/*/*.patch patches/openssl/*/series.yml patches/openssl/*/*.patch],
      "build tasks" => %w[
        tasks/ruby_builder.rb
        tasks/ruby_builder/**/*.{c,rb}
        tasks/license_audit.rb
        tasks/license_audit/**/*.rb
        tasks/release_archive.rb
        tasks/download_cache.rb
        tasks/ruby_source.rb
      ],
      "library code" => %w[
        lib/outfit/platform.rb
        lib/outfit/download.rb
        lib/outfit/archive.rb
        lib/outfit/license_policy.rb
        lib/outfit/binary.rb
        lib/outfit/binary/**/*.rb
        lib/outfit/ruby_contents.rb
      ],
    }.freeze

    # Files an input's globs match that are not part of it: the pins,
    # which are an input of their own, and the pins of what checks the
    # phone rubies with ruby/spec, which no ruby is built from.
    LEFT_OUT = { "inputs" => %w[inputs/sources.yml inputs/phones.yml] }.freeze

    # The inputs every key has, whatever else it names.
    OWN = %w[build toolchain].freeze

    # The commands whose first line of output names the toolchain's
    # versions, for the ruby of +platform+ built by +cc+ (the C
    # compiler's name). Windows' toolchain is pinned in sources.yml, and
    # Android's NDK too. iOS's and visionOS's is Xcode's: its compiler, the build of each
    # SDK it links against, and the Ruby that runs the build, which makes
    # Ruby's generated files. Its Ruby has no JIT, so no Rust compiler is
    # among them.
    def self.probes(platform, cc:)
      return [] if platform.respond_to?(:windows?) && platform.windows?
      return xcode_probes(platform.targets) if Mobile::APPLE.include?(platform.name)
      return [["rustc", "--version"]] if platform.name == "android"

      [[cc, "--version"], ["rustc", "--version"]]
    end

    def self.xcode_probes(targets)
      sdks = targets.map { |target| ["xcrun", "--sdk", target.sdk, "--show-sdk-build-version"] }
      [["xcodebuild", "-version"], ["xcrun", "clang", "--version"], *sdks, [RbConfig.ruby, "--version"]]
    end
    private_class_method :xcode_probes

    # Runs each of +probes+ and returns its first line of output, or
    # "not found", by the command.
    def self.toolchain(probes)
      probes.to_h do |command|
        out, status = Open3.capture2e(*command)
        [command.join(" "), status.success? ? out.lines.first.to_s.strip : "failed"]
      rescue SystemCallError
        [command.join(" "), "not found"]
      end
    end

    # +describing+ is a String naming the platform and the computer;
    # +toolchain+ is what .toolchain returned. +inputs+
    # names the files of each input, as globs under +root+, and +left_out+
    # the files an input's globs match that are not part of it (by
    # default a ruby's, INPUTS and LEFT_OUT); +values+ names inputs that
    # are no file, such as some of a file's pins, each a value JSON can
    # hold. A value named as another input would hide that input's
    # digest, so that a change to it went unseen, and raises
    # ArgumentError.
    def initialize(root:, describing:, toolchain:, inputs: INPUTS, left_out: LEFT_OUT, values: {})
      clash = values.keys.find { |name| inputs.key?(name) || OWN.include?(name) }
      raise ArgumentError, "a key's value #{clash} has the name of another of its inputs" if clash

      @root = root
      @describing = describing
      @toolchain = toolchain
      @inputs = inputs
      @left_out = left_out
      @values = values
    end

    # A digest by the name of each input.
    def parts
      @parts ||= @inputs.to_h { |name, globs| [name, digest_files(name, globs)] }
        .merge(@values.transform_values { |value| Digest::SHA256.hexdigest(JSON.generate(value)) })
        .merge("build" => Digest::SHA256.hexdigest(@describing), "toolchain" => Digest::SHA256.hexdigest(JSON.generate(@toolchain)))
    end

    # One digest of every input, which names what was built from them.
    def digest
      Digest::SHA256.hexdigest(JSON.generate(parts.sort.to_h))
    end

    # The key as the JSON a ruby's key file holds.
    def to_json(*)
      JSON.pretty_generate("parts" => parts, "toolchain" => @toolchain, "build" => @describing)
    end

    # Why a ruby recorded as +recorded+ (the JSON of its key file, or
    # nil when it has none or it does not parse) is not one built from
    # these inputs: a sentence naming each input that changed, or nil
    # when none did.
    def mismatch(recorded)
      before = recorded_parts(recorded) or return "it records no key"
      changed = parts.keys.select { |name| before[name] != parts[name] }
      return nil if changed.empty?

      "its #{changed.join(' and ')} changed since it was built"
    end

    private def recorded_parts(recorded)
      JSON.parse(recorded.to_s).fetch("parts")
    rescue JSON::ParserError, KeyError, TypeError
      nil
    end

    private def digest_files(name, globs)
      left = @left_out.fetch(name, [])
      files = globs.flat_map { |glob| Dir.glob(glob, base: @root) }.uniq.sort - left
      digest = Digest::SHA256.new
      files.each do |file|
        path = File.join(@root, file)
        next unless File.file?(path)

        digest << file << "\0" << Digest::SHA256.file(path).hexdigest << "\n"
      end
      digest.hexdigest
    end
  end
end
