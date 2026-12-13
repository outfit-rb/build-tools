# frozen_string_literal: true

# MSpec's configuration for ruby/spec in the app on the iOS Simulator
# (RubySpec::Phone::Simulator), which mspec-run loads after ruby/spec's
# default.mspec, as it parses its options, before it requires MSpec.
#
# iOS lets no app start a program, and the iOS ruby holds none, so the
# Ruby under test can't start a Ruby of its own. MSpec's ruby_exe, which
# every example that does so calls, skips the example here, as MSpec's
# own skips it on WASI, which has no processes either
# (mspec/helpers/ruby_exe.rb); MSpec counts a skipped example as neither
# passed nor failed. MSpec would refuse to start at all, since it looks
# for the Ruby under test as it loads, so RUBY_EXE names the program
# RbConfig.ruby names first, and MSpec is required here, so that the
# ruby_exe below replaces MSpec's own. It raises SkippedSpecError, as
# MSpec's skip does, since fixtures' own classes call ruby_exe too, and
# skip is MSpec's matchers' alone.
require "rbconfig"
RUBY_EXE = RbConfig.ruby
require "mspec"

private def ruby_exe(*)
  raise SkippedSpecError, "iOS lets no app start a program, and the iOS ruby holds none"
end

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
