# frozen_string_literal: true

#--
# SPDX-FileComment: Adapted from setdef/Fledge's .github/scripts/plant_gpl.rb
#   (d1763032), itself from the "Fail the audit with a GPL library and a
#   GPL gem slipped in" step of .github/workflows/ci.yml on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
#++

require "fileutils"
require "rubygems"
require "yaml"
require_relative "../test/support/binaries"
require_relative "ruby_builder"

# Slips two pieces of GPL code into an unpacked ruby, for CI to prove
# that the license audit still refuses them (license-checks.sh).
#
# The first is a compiled Ruby extension in the platform's own format (a
# Mach-O bundle, an ELF shared object, or a PE DLL, as test/support/
# binaries.rb writes them) where Ruby keeps its extensions, carrying the
# GPL's words. The second is a gem whose specification declares
# GPL-3.0-only. .github/scripts/plant_gpl.rb makes the call, with the
# platform and the tree it is given.
class GplPlanter
  # What a call that lacks its platform or its folder says.
  USAGE = "usage: plant_gpl.rb PLATFORM TREE"

  # The words of the GPL that the extension and the gem carry.
  NOTICE = "Licensed under the GNU General Public License, version 3"

  # A planter of GPL code in the ruby unpacked at the second of +argv+,
  # of the platform the first names in +licenses+ (the license map's
  # file, inputs/licenses.yml by default).
  def initialize(argv, licenses: File.expand_path("../inputs/licenses.yml", __dir__))
    @platform, @tree = argv
    @licenses = licenses
  end

  # Plants the extension and the gem, and returns the extension's path
  # within the tree, which the audit has to name. Aborts, planting
  # nothing, when the platform or the folder is missing.
  def call
    abort USAGE unless @platform && @tree && File.directory?(@tree)

    extension = plant_extension
    plant_gem
    extension
  end

  private def facts
    @facts ||= YAML.safe_load_file(@licenses).fetch("platforms").fetch(@platform)
  end

  # An iOS ruby keeps one Ruby in each XCFramework slice, whose first
  # gets the planted files, and an Android ruby each ABI's arch folder,
  # named in braces, whose first does; every other ruby keeps Ruby at its
  # top.
  private def prefix
    facts.fetch("prefixes", [""]).first
  end

  private def abi
    @abi ||= RubyBuilder.ruby_abi(File.join(@tree, prefix, "lib", "ruby"))
  end

  private def binary
    notice = { payload: NOTICE }
    case facts.fetch("os")
    when "darwin", "ios" then Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], **notice)
    when "windows" then Binaries.pe(needed: %w[KERNEL32.dll], **notice)
    else Binaries.elf(needed: %w[libc.so.6], **notice)
    end
  end

  private def plant_extension
    arch = facts.fetch("arch").sub(/\{([^,}]+)[^}]*\}/, '\1')
    extension = "#{prefix}lib/ruby/#{abi}/#{arch}/gpl_thing.#{facts.fetch('so')}"
    FileUtils.mkdir_p(File.dirname(File.join(@tree, extension)))
    File.binwrite(File.join(@tree, extension), binary)
    extension
  end

  private def plant_gem
    gems = File.join(@tree, prefix, "lib", "ruby", "gems", abi)
    spec = Gem::Specification.new do |gem|
      gem.name = "copyleft"
      gem.version = "1.0.0"
      gem.summary = "GPL code that must not ship"
      gem.authors = ["Outfit's CI"]
      gem.licenses = ["GPL-3.0-only"]
    end
    File.write(File.join(gems, "specifications", "copyleft-1.0.0.gemspec"), spec.to_ruby)
    FileUtils.mkdir_p(File.join(gems, "gems", "copyleft-1.0.0"))
    File.write(File.join(gems, "gems", "copyleft-1.0.0", "copyleft.rb"), "# #{NOTICE}\n")
  end
end
