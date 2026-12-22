# frozen_string_literal: true

# MSpec's configuration for ruby/spec in the app on the iOS Simulator
# (RubySpec::Phone::Simulator), which mspec-run loads after ruby/spec's
# default.mspec, as it parses its options, before it requires MSpec.

# An app on an iPhone gets EPERM from fork, so the iOS ruby is built
# without it (RubyBuilder::IOSCrossBuild::MISSING). ruby/spec runs the
# examples that Process.respond_to?(:fork) guards wherever it is true, and
# they pass in the Simulator, where fork works, so no example would fail
# a ruby that offers it. This raise ends the launch, and fails the check,
# when the ruby does.
raise "the iOS ruby offers Process.fork, which no app on an iPhone can call" if Process.respond_to?(:fork)

# iOS lets no app start a program, and the iOS ruby holds none, so the
# Ruby under test can't start a Ruby of its own. MSpec's ruby_exe, which
# every example that does so calls, skips the example here, as MSpec's
# own skips it on WASI, which has no processes either
# (mspec/helpers/ruby_exe.rb), and says what it would have started. It
# raises SkippedSpecError, as MSpec's skip does, since fixtures' own
# classes call ruby_exe too, and skip is MSpec's matchers' alone.
#
# MSpec would refuse to start at all, since it looks for the Ruby under
# test as it loads, so RUBY_EXE names the program RbConfig.ruby names
# first, and MSpec is required here, so that the ruby_exe below replaces
# MSpec's own.
require "rbconfig"
RUBY_EXE = RbConfig.ruby
require "mspec"

private def ruby_exe(code = nil, options = {})
  raise SkippedSpecError, "iOS lets no app start a program: #{ruby_cmd(code, options.except(:escape))}"
end

# The iOS ruby lacks expect.rb, whose spec requires it as it loads. This
# is the require of that file, which goes on without it, so that its
# examples fail one by one, where a LoadError would leave MSpec to name
# the file alone, by its path on this simulator.
def self.require(name)
  super
rescue LoadError
  raise unless name == "expect"

  false
end

# Lets a spec file start a program of the Mac's outside its examples, as
# the file loads and in before :all, and none inside one, its before :each
# included (simulator_device.c). An example whose program was refused and
# that then fails is a skipped one: what it would have found the program
# do says nothing of the ruby, and a new Ruby's example that starts a
# program mustn't hold that Ruby's release. One that passes without its
# program passes.
class Programs
  def load
    ENV["SPEC_PROGRAMS"] = "start"
  end

  def before(_state)
    ENV.delete("SPEC_PROGRAMS")
  end

  def after(_state)
    load
  end
end
Programs.new.then { |programs| %i[load before after].each { |action| MSpec.register action, programs } }

module RefusedProgramSkips
  def actions(action, *arguments)
    return super unless action == :exception && ENV["SPEC_PROGRAMS"] == "refused"

    skip = SkippedSpecError.new("iOS lets no app start a program, and without it: #{arguments.first.message.lines(chomp: true).join(' ')}")
    super(:exception, ExceptionState.new(current&.state, nil, skip))
  end
end
MSpec.singleton_class.prepend(RefusedProgramSkips)

# Says on standard error, which the app writes to output.txt, which
# example starts. An example that waits in C with Ruby's lock on its VM
# held keeps MSpec's --timeout from running, so nothing else would name
# it: the last of these lines does. The line goes to STDERR itself, not
# through warn or $stderr, which examples silence or take over to read
# what they print.
class StartingExample
  def before(state)
    STDERR.write("starting: #{state.description}\n")
  end
end
MSpec.register :before, StartingExample.new
