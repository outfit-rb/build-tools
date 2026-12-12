# frozen_string_literal: true

module Outfit
  module LicensePolicy
    NOTICE_ONLY = %w[
      0BSD
      Apache-2.0
      Artistic-1.0-Perl
      BSD-2-Clause
      BSD-3-Clause
      BSL-1.0
      bzip2-1.0.6
      CC-BY-2.5
      CC0-1.0
      CDLA-Permissive-2.0
      ISC
      LicenseRef-MinGW-w64-runtime
      LicenseRef-krb5
      MIT
      MIT-0
      OFL-1.1
      PSF-2.0
      PostgreSQL
      Ruby
      Unicode-3.0
      Unicode-DFS-2016
      Unlicense
      WTFPL
      Zlib
      blessing
    ].freeze

    FILE_LEVEL = %w[EPL-2.0 MPL-2.0].freeze

    SHARED_LIBRARY = %w[LGPL-2.1-only LGPL-2.1-or-later LGPL-3.0-only LGPL-3.0-or-later].freeze
    SOURCE_OFFER = %w[CPL-1.0].freeze

    EXCEPTIONS = %w[Bison-exception-2.2 GCC-exception-3.1 LLVM-exception].freeze

    ALIASES = { "BSDL" => "BSD-2-Clause", "PSFL" => "PSF-2.0" }.freeze

    CATEGORIES = %i[notice_only file_level source_offer shared_library forbidden].freeze

    def self.category(expression)
      Expression.new(expression).category
    end

    def self.notice_only?(expression)
      category(expression) == :notice_only
    end

    def self.gem_license(licenses)
      return "NOASSERTION" if licenses.empty?

      licenses.map { |license| ALIASES.fetch(license, license) }.uniq.join(" OR ")
    end

    class Expression
      def initialize(text)
        @tokens = text.to_s.scan(/\(|\)|[A-Za-z0-9.+:-]+/)
      end

      def category
        return :forbidden if @tokens.empty?

        result = disjunction
        @tokens.empty? ? result : :forbidden
      end

      private def disjunction
        operands("OR") { conjunction }.min_by { |category| rank(category) } || :forbidden
      end

      private def conjunction
        operands("AND") { exception }.max_by { |category| rank(category) } || :forbidden
      end

      private def operands(operator)
        categories = [yield]
        categories << yield while @tokens.first == operator && @tokens.shift
        categories
      end

      private def rank(category)
        CATEGORIES.index(category) || CATEGORIES.size
      end

      private def exception
        license = atom
        return license unless @tokens.first == "WITH"

        @tokens.shift
        EXCEPTIONS.include?(@tokens.shift) ? :notice_only : :forbidden
      end

      private def atom
        token = @tokens.shift
        return classify(token.to_s) unless token == "("

        inner = disjunction
        (@tokens.shift == ")") ? inner : :forbidden
      end

      private def classify(id)
        id = ALIASES.fetch(id, id)
        return :notice_only if NOTICE_ONLY.include?(id)
        return :file_level if FILE_LEVEL.include?(id)
        return :source_offer if SOURCE_OFFER.include?(id)
        return :shared_library if SHARED_LIBRARY.include?(id)

        :forbidden
      end
    end
  end
end
