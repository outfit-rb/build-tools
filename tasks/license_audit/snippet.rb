# frozen_string_literal: true

class LicenseAudit
  # Code of another project inside one of Outfit's patches, which the
  # patch marks with SPDX-SnippetBegin and SPDX-SnippetEnd, as REUSE
  # reads such a block: the patch, by its path in the patches folder,
  # and the license and copyright lines the block gives. A block that
  # gives no license has the license nil, which no entry of the map
  # covers.
  class Snippet < Data.define(:patch, :license, :copyrights)
    # The tags' common prefix, apart from their names, since REUSE reads a
    # tag and its value wherever this file spells one out whole.
    SPDX = "SPDX-"
    BLOCK = /#{SPDX}SnippetBegin(.*?)#{SPDX}SnippetEnd/m
    LICENSE = /^\W*#{SPDX}License-Identifier:[ \t]*(.+?)[ \t]*$/
    COPYRIGHT = /^\W*#{SPDX}SnippetCopyrightText:[ \t]*(.+?)[ \t]*$/

    # The snippets in +text+, the patch at +patch+.
    def self.in(text, patch)
      text.scan(BLOCK).map do |(block)|
        new(patch:, license: block.to_s[LICENSE, 1], copyrights: block.to_s.scan(COPYRIGHT).flatten)
      end
    end

    def to_s
      "#{license || 'no license'} (#{copyrights.empty? ? 'no copyright' : copyrights.join(', ')})"
    end
  end
end
