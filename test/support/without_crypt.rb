# frozen_string_literal: true

require_relative "../../tasks/ruby_builder"

# Runs its block as with a license map that lists musl's hash functions
# for no ruby, as a caller's may: this repository's lists them for the
# default glibc Linux rubies.
module WithoutCrypt
  private def without_crypt
    crypt = RubyBuilder::Crypt.singleton_class
    held = crypt.instance_method(:held?)
    crypt.remove_method(:held?)
    crypt.define_method(:held?) { |*, **| false }
    yield
  ensure
    crypt.remove_method(:held?)
    crypt.define_method(:held?, held)
  end
end
