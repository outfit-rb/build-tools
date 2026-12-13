# frozen_string_literal: true

module Outfit
  module LicensePolicy
    NOTICE_ONLY = %w[
      Apache-2.0
      BSD-2-Clause
      BSD-3-Clause
      BSL-1.0
      CC0-1.0
      CDLA-Permissive-2.0
      dtoa
      HPND-Markus-Kuhn
      ICU
      ISC
      LicenseRef-MinGW-w64-runtime
      LicenseRef-public-domain
      LicenseRef-Unicode-mapping-files
      LicenseRef-X0213-tables
      MIT
      MIT-0
      OFL-1.1
      PSF-2.0
      Ruby
      Ruby-pty
      Unicode-3.0
      Zlib
    ].freeze

    SOURCE_IN_RUBY = %w[Artistic-1.0-Perl].freeze

    ATTRIBUTION = %w[CC-BY-2.5].freeze

    FILE_LEVEL = %w[MPL-2.0].freeze

    SHARED_LIBRARY = %w[LGPL-2.1-only LGPL-2.1-or-later LGPL-3.0-only LGPL-3.0-or-later].freeze
    SOURCE_OFFER = %w[GPL-1.0-or-later GPL-2.0-or-later].freeze

    EXCEPTIONS = %w[Bison-exception-2.2 GCC-exception-2.0 GCC-exception-2.0-note GCC-exception-3.1 LLVM-exception].freeze

    ALIASES = { "BSDL" => "BSD-2-Clause", "PSFL" => "PSF-2.0" }.freeze

    CATEGORIES = %i[notice_only source_in_ruby attribution file_level shared_library source_offer forbidden].freeze

    DEFAULT = %i[notice_only source_in_ruby].freeze

    OPT_IN = %i[notice_only source_in_ruby attribution file_level shared_library source_offer].freeze

    def self.category(expression)
      Expression.new(expression).category
    end

    def self.allowed?(expression, opt_in:)
      (opt_in ? OPT_IN : DEFAULT).include?(category(expression))
    end

    def self.notice_only?(expression)
      category(expression) == :notice_only
    end

    def self.all_of(expressions)
      return expressions.first.to_s if expressions.uniq.size == 1

      terms = expressions.flat_map { |expression| top_level(expression, "AND") }.map { |term| (top_level(term, "OR").size > 1) ? "(#{term})" : term }
      terms.empty? ? "NOASSERTION" : terms.uniq.join(" AND ")
    end

    def self.top_level(expression, operator)
      depth = 0
      operands = [[]] # : Array[Array[String]]
      expression.scan(/\(|\)|[^\s()]+/).map(&:to_s).each do |token|
        depth += { "(" => 1, ")" => -1 }.fetch(token, 0)
        (depth.zero? && token == operator) ? operands << [] : operands.fetch(-1) << token
      end
      operands.map { |tokens| tokens.join(" ").gsub("( ", "(").gsub(" )", ")") }
    end

    def self.ids(expression)
      expression.scan(/[A-Za-z0-9.+:-]+/).map(&:to_s).reject { |token| %w[AND OR WITH NOASSERTION NONE].include?(token) }.uniq.sort
    end

    def self.licenses(expression)
      ids(expression) - expression.scan(/\bWITH\s+([A-Za-z0-9.+:-]+)/).flatten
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
        return :source_in_ruby if SOURCE_IN_RUBY.include?(id)
        return :attribution if ATTRIBUTION.include?(id)
        return :file_level if FILE_LEVEL.include?(id)
        return :source_offer if SOURCE_OFFER.include?(id)
        return :shared_library if SHARED_LIBRARY.include?(id)

        :forbidden
      end
    end
  end
end
