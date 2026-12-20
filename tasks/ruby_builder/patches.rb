# frozen_string_literal: true

require_relative "../../patches/lib/series"

class RubyBuilder
  # Outfit's patches to Ruby's source and to OpenSSL's, from the patches
  # submodule, which pins outfit-rb/patches by commit: each line of Ruby's
  # patches in a folder named for it, such as 4.1, and each line of
  # OpenSSL's in a folder of OPENSSL, such as 3.5, with each platform's
  # series in its series.yml.
  module Patches
    FOLDER = File.join(ROOT, "patches")
    OPENSSL = File.join(FOLDER, "openssl")

    # Applies +platform+'s series of the line of +name+'s version +version+
    # (4.1 for 4.1.0-dev) in +lines+, the folder of the lines of +name+'s
    # patches, to the unpacked source +source+. Raises when the line has
    # no folder, no series for the platform, or a patch does not apply, as when a
    # new release has moved the lines it changes.
    def self.apply(source, platform, version, lines: FOLDER, name: "Ruby")
      line = version[/\A\d+\.\d+/] or raise "#{version} names no line of #{name}"
      folder = File.join(lines, line)
      raise Series::Failure, "the patches have no folder #{folder} for the line #{line}" unless File.directory?(folder)

      Series.load(folder, platform).apply(source)
    rescue Series::Failure => e
      raise "Outfit's patches for #{platform} do not apply to #{name} #{version}: #{e.message}"
    end

    # Applies +platform+'s series of the line of OpenSSL's version
    # +version+ (3.5 for every 3.5 release) to OpenSSL's unpacked source
    # +source+, as .apply does.
    def self.apply_openssl(source, platform, version) = apply(source, platform, version, lines: OPENSSL, name: "OpenSSL")
  end
end
