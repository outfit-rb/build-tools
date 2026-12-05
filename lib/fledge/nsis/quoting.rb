# frozen_string_literal: true

module Fledge
  class Nsis
    # Text inside an NSIS script, written as NSIS reads a string.
    module Quoting # :nodoc:
      # +text+ inside an NSIS string in double quotes: a dollar sign
      # doubled, so NSIS reads no variable in it, and a double quote as
      # <tt>$\"</tt> (NSIS's "Script File Format").
      private def nsis(text)
        text.gsub("$", "$$").gsub('"', '$\\"')
      end

      private def quote(text)
        "\"#{nsis(text)}\""
      end
    end
  end
end
