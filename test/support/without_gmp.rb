# frozen_string_literal: true

require_relative "../../tasks/ruby_builder"

# Runs its block as with a license map that lists GMP for no ruby, as a
# caller's may: this repository's lists it for every platform's opt-in
# ruby.
module WithoutGmp
  private def without_gmp
    gmp = RubyBuilder::Gmp.singleton_class
    held = gmp.instance_method(:held?)
    gmp.remove_method(:held?)
    gmp.define_method(:held?) { |*, **| false }
    yield
  ensure
    gmp.remove_method(:held?)
    gmp.define_method(:held?, held)
  end
end
