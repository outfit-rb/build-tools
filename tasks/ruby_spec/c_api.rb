# frozen_string_literal: true

module RubySpec
  module Phone
    # The extensions of ruby/spec's C API specs, compiled for a phone on
    # the computer that runs the check. Each spec compiles its extension
    # as it loads (optional/capi/spec_helper.rb, compile_extension), with
    # mkmf and the computer's compiler, which no phone has; it takes one
    # already compiled instead when the file is there, newer than its
    # source, ruby/spec's rubyspec.h, Ruby's headers, and libruby. So the
    # device compiles each where the spec looks, with the compiler an
    # app's build uses, against the ruby in the app, and the check gives
    # each file a newer time than every one of those.
    class CApi
      # +spec+ is the folder that holds ruby/spec as ruby/, for Ruby
      # +version+ (RUBY_VERSION, such as 4.1.0), whose extensions end in
      # +extension+ (RbConfig's DLEXT).
      def initialize(spec, version:, extension:)
        @spec = spec
        @version = version
        @extension = extension
      end

      # The C source of each spec's extension.
      def sources
        Dir.glob(File.join(@spec, "ruby", "optional", "capi", "ext", "*_spec.c"))
      end

      # Where the spec looks for the extension compiled from +source+:
      # ext/ruby/VERSION in ruby/spec's folder (spec_helper.rb, OBJDIR).
      def output(source)
        File.join(@spec, "ruby", "ext", "ruby", @version, "#{File.basename(source, '.c')}.#{@extension}")
      end

      # Yields each source and its output, for the device to compile one
      # into the other, then gives every output the time +now+.
      def compile(now: Time.now)
        outputs = sources.map do |source|
          FileUtils.mkdir_p(File.dirname(output(source)))
          yield source, output(source)
          output(source)
        end
        File.utime(now, now, *outputs)
      end
    end
  end
end
