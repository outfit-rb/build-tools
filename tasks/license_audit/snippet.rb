# frozen_string_literal: true

class LicenseAudit
  # Code of another project inside a file of Outfit's, such as one of
  # its patches, which the file marks with SPDX-SnippetBegin and
  # SPDX-SnippetEnd, as REUSE reads such a block: the file, by its path
  # in the patches folder for a patch, and the license and copyright
  # lines the block gives. A block that
  # gives no license has the license nil, which no entry of the map
  # covers.
  class Snippet < Data.define(:path, :license, :copyrights)
    # The tags' common prefix, apart from their names, since REUSE reads a
    # tag and its value wherever this file spells one out whole.
    SPDX = "SPDX-"
    BLOCK = /#{SPDX}SnippetBegin(.*?)#{SPDX}SnippetEnd/m
    LICENSE = /^\W*#{SPDX}License-Identifier:[ \t]*(.+?)[ \t]*$/
    COPYRIGHT = /^\W*#{SPDX}SnippetCopyrightText:[ \t]*(.+?)[ \t]*$/

    # The snippets in +text+, the file at +path+.
    def self.in(text, path)
      text.scan(BLOCK).map do |(block)|
        new(path:, license: block.to_s[LICENSE, 1], copyrights: block.to_s.scan(COPYRIGHT).flatten)
      end
    end

    def to_s
      "#{license || 'no license'} (#{copyrights.empty? ? 'no copyright' : copyrights.join(', ')})"
    end
  end
end
