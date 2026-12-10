# frozen_string_literal: true

require_relative "../../patches/lib/series"

class RuntimeBuilder
  # Outfit's patches to Ruby's source, from the patches submodule, which
  # pins outfit-rb/patches by commit: each line of Ruby's patches in a
  # folder named for it, such as 4.1, with each platform's series in
  # its series.yml.
  module Patches
    FOLDER = File.join(ROOT, "patches")

    # Applies +platform+'s series of the line of Ruby +version+ (4.1 for
    # 4.1.0-dev) to the unpacked source +source+. Raises when the line has
    # no series for the platform, or a patch does not apply, as when a
    # new Ruby has moved the lines it changes.
    def self.apply(source, platform, version)
      line = version[/\A\d+\.\d+/] or raise "#{version} names no line of Ruby"
      Series.load(File.join(FOLDER, line), platform).apply(source)
    rescue Series::Failure => e
      raise "Outfit's patches for #{platform} do not apply to Ruby #{version}: #{e.message}"
    end
  end
end
