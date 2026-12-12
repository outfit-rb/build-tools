# frozen_string_literal: true

require_relative "../../patches/lib/series"

class RubyBuilder
  # Outfit's patches to Ruby's source, from the patches submodule, which
  # pins outfit-rb/patches by commit: each line of Ruby's patches in a
  # folder named for it, such as 4.1, with each platform's series in
  # its series.yml.
  module Patches
    FOLDER = File.join(ROOT, "patches")

    # Applies +platform+'s series of the line of +name+'s version +version+
    # (4.1 for 4.1.0-dev) in +lines+, the folder of the lines of +name+'s
    # patches, to the unpacked source +source+. Raises when the line has
    # no series for the platform, or a patch does not apply, as when a
    # new release has moved the lines it changes.
    def self.apply(source, platform, version, lines: FOLDER, name: "Ruby")
      line = version[/\A\d+\.\d+/] or raise "#{version} names no line of #{name}"
      Series.load(File.join(lines, line), platform).apply(source)
    rescue Series::Failure => e
      raise "Outfit's patches for #{platform} do not apply to #{name} #{version}: #{e.message}"
    end
  end
end
