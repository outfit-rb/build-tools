# frozen_string_literal: true

class RubyBuilder
  # YJIT in a Windows ruby, which Ruby's maintainers support only in
  # builds made with Microsoft's compiler. A Windows ruby holds it where
  # the pins give a Rust for its platform, and its build then shows that it
  # compiles code there (.check), and the check of ruby/spec that Ruby
  # behaves with it as without it (EVERY_METHOD).
  module Yjit
    # The options with which YJIT compiles each method on its first call,
    # where it would wait for the thirtieth.
    EVERY_METHOD = %w[--yjit --yjit-call-threshold=1].freeze

    # What a ruby with YJIT runs: YJIT is off until +turned_on+, and then
    # compiles a method that is called often.
    def self.script(turned_on)
      <<~RUBY
        #{turned_on}
        raise "YJIT is off" unless RubyVM::YJIT.enabled?

        def twice(number) = number + number
        sum = (1..1000).sum { |number| twice(number) }
        raise "a method that YJIT compiles gave \#{sum}, not 1001000" unless sum == 1_001_000

        compiled = RubyVM::YJIT.runtime_stats[:compiled_iseq_count]
        raise "YJIT compiled nothing of a method called 1000 times" unless compiled.positive?
      RUBY
    end

    # A program that turns YJIT on as it runs.
    ENABLING = script(<<~RUBY).freeze
      raise "YJIT is on before the program turns it on" if RubyVM::YJIT.enabled?

      RubyVM::YJIT.enable
    RUBY

    # A program that starts with YJIT on.
    ENABLED = script("").freeze

    # What a ruby without YJIT runs.
    ABSENT = %(raise "this ruby holds YJIT, and the pins give no Rust for it" if defined?(RubyVM::YJIT))

    # The downloads of Rust, by name, that the pins +sources+ give for the
    # Windows +platform+ (its name), or nil where they give none.
    def self.rust(sources, platform)
      sources.dig("ruby-build", "rust", "platforms", platform)
    end

    # Fails unless the +ruby+ program, run with +builder+ in the
    # environment +env+, has YJIT where the ruby holds it (+held+), off
    # until a program or --yjit turns it on, and only there.
    def self.check(builder, ruby, held:, env: {})
      return builder.run(env, ruby, "-e", ABSENT) unless held

      builder.run(env, ruby, "-e", ENABLING)
      builder.run(env, ruby, "--yjit", "-e", ENABLED)
      puts "YJIT compiles code in #{ruby}, once a program or --yjit turns it on"
    end
  end
end
