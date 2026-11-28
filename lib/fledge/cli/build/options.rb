# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../../error"

module Fledge
  class CLI
    class Build
      # What <tt>fledge build</tt>'s and a phone's +project+'s arguments
      # ask for, read as GNU's conventions read options, except that a
      # separate value may not start with a dash (write it after
      # <tt>=</tt>, as in <tt>--out=./-x</tt>): the
      # <tt>--out</tt> folder, the identity <tt>--sign</tt> signs a
      # desktop app with, or the developer's own command
      # <tt>--sign-command</tt> signs a Windows app with, the keychain
      # profile <tt>--notarize</tt> has Apple notarize a signed macOS app
      # with, the app <tt>--from</tt> builds from, and
      # the one PATH, with <tt>--</tt> ending the options. Every operand
      # is a PATH, whatever its name.
      class Options < Data.define(:out, :path, :sign, :from, :sign_command, :notarize)
        # The options +argv+ gives. Given +phone+, the name of the phone
        # whose project the command writes, as <tt>fledge ios
        # project</tt> gives it, the options that only a desktop app
        # takes are refused. Raises
        # Fledge::UsageError for an option it does not know, one without
        # its value (its next word starting with a dash is no value), or
        # more than one PATH, and for the <tt>--target</tt>
        # Fledge 0.0.1.pre.7 and earlier took, saying why it went.
        def self.parse(argv, phone: nil)
          values = {} # : Hash[String, String]
          paths = [] # : Array[String]
          arguments = argv.dup
          while (argument = arguments.shift)
            case argument
            when "-o" then values["--out"] = value_of(argument, arguments, "DIR")
            when *VALUES.keys then values[argument] = value_of(argument, arguments, VALUES.fetch(argument))
            when /\A(--[a-z-]+)=(.*)\z/m
              option = ::Regexp.last_match(1).to_s
              raise UsageError, "#{option} is gone: a build is for this computer. Build each platform's app on that platform." if option == "--target"
              raise UsageError, "unrecognized option '#{argument}'" unless VALUES.key?(option)

              values[option] = attached_value_of(option, ::Regexp.last_match(2).to_s, VALUES.fetch(option))
            when "--" then paths.concat(arguments.shift(arguments.size))
            when "-t", "--target" then raise UsageError, "#{argument} is gone: a build is for this computer. Build each platform's app on that platform."
            when /\A-./ then raise UsageError, "unrecognized option '#{argument}'"
            else paths << argument
            end
          end
          raise UsageError, "takes one PATH, but got #{paths.map { |p| "'#{p}'" }.join(' and ')}" if paths.size > 1

          check(values, phone)
          new(out: values.fetch("--out", DEFAULT_OUT), path: paths.first || ".", sign: values["--sign"], from: values["--from"],
            sign_command: values["--sign-command"], notarize: values["--notarize"])
        end

        # Each option that takes a value, and the name of that value.
        VALUES = { "--out" => "DIR", "--sign" => "IDENTITY", "--from" => "APP", "--sign-command" => "COMMAND", "--notarize" => "PROFILE" }.freeze

        # Raises Fledge::UsageError for options +values+ that cannot go
        # together, or with the phone +phone+.
        private_class_method def self.check(values, phone)
          raise UsageError, "--sign and --sign-command each sign the app; give one of them" if values["--sign"] && values["--sign-command"]
          raise UsageError, "--notarize needs --sign IDENTITY, the Developer ID Application identity Apple notarizes" if values["--notarize"] && !values["--sign"]
          return unless phone

          signing = %w[--sign --sign-command].find { |option| values.key?(option) }
          raise UsageError, "#{signing} signs desktop apps; sign a phone's app with Xcode or Gradle" if signing
          raise UsageError, "--from builds this computer's app from one fledge built; a phone's project is written from its project alone" if values["--from"]
        end

        # The long spelling of each short flag, for a message that tells
        # how to write a value that starts with a dash.
        LONG = { "-o" => "--out", "-d" => "--device" }.freeze

        # The value after +option+ in +arguments+, which names a +name+
        # such as <tt>DIR</tt>, taken off the front of +arguments+. A word
        # that starts with a dash is the next option, so it is refused,
        # as are the empty word and a missing one; a value that starts
        # with a dash is written after an equals sign, as in
        # <tt>--out=./-x</tt>. Raises Fledge::UsageError.
        def self.value_of(option, arguments, name)
          word = arguments.shift
          if word&.match?(/\A-./)
            raise UsageError, "#{option} needs #{article(name)} #{name}, but the next word, '#{word}', starts with a dash; " \
              "write a value that starts with a dash as #{LONG.fetch(option, option)}=VALUE"
          end

          attached_value_of(option, word, name)
        end

        # The value an equals sign attaches to +option+, a +name+ that
        # is not empty. Raises Fledge::UsageError.
        private_class_method def self.attached_value_of(option, value, name)
          raise UsageError, "#{option} needs #{article(name)} #{name}" if value.nil? || value.empty?

          value
        end

        # "an" before the vowel +name+ starts with, and "a" before anything else.
        private_class_method def self.article(name)
          name.match?(/\A[AEIOU]/) ? "an" : "a"
        end
      end
    end
  end
end
