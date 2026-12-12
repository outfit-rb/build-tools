# frozen_string_literal: true

require_relative "archive"
require_relative "error"

module Outfit
  class Platform < Data.define(:name)
    NAMES = %w[arm64-darwin x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl x64-mingw-ucrt aarch64-mingw-ucrt].freeze

    MACOS_MINIMUM = "26.0"

    GLIBC_MINIMUM = "2.28"

    DEFAULT_GLIBC_MINIMUMS = { "aarch64-linux" => "2.39" }.freeze

    def self.names
      NAMES
    end

    def self.find(name)
      return new(name:) if NAMES.include?(name)

      raise UsageError, "'#{name}' is not a platform Outfit builds rubies for. Platforms: #{NAMES.join(', ')}."
    end

    def self.local(gem_platform = Gem::Platform.local)
      name = target_name(gem_platform)
      return new(name:) if NAMES.include?(name)

      raise Error, "Outfit builds no ruby for this computer's platform (#{gem_platform}). " \
        "Build on one it has: #{NAMES.join(', ')}."
    end

    private_class_method def self.target_name(gem_platform) # :nodoc:
      cpu = gem_platform.cpu
      os = gem_platform.os
      version = gem_platform.version
      return "#{cpu}-darwin" if os == "darwin"
      return "#{cpu}-linux" if os == "linux" && [nil, "gnu"].include?(version)

      gem_platform.to_s
    end

    def windows?
      name.end_with?("-mingw-ucrt")
    end

    def os
      return "windows" if windows?

      name.end_with?("-darwin") ? "darwin" : "linux"
    end

    def cpu
      name.start_with?("x86_64-", "x64-") ? "x86_64" : "aarch64"
    end

    def macos_minimum
      (os == "darwin") ? MACOS_MINIMUM : nil
    end

    def musl?
      name.end_with?("-linux-musl")
    end

    def glibc_minimum(opt_in: false)
      return nil unless os == "linux" && !musl?

      opt_in ? GLIBC_MINIMUM : DEFAULT_GLIBC_MINIMUMS.fetch(name, GLIBC_MINIMUM)
    end

    def to_s
      name
    end
  end
end
