# frozen_string_literal: true

module RubySpec
  # The examples that fail on a phone's ruby in its app, each with the
  # reason it fails there (RubySpec::FAILING holds them by platform).
  module PhoneFailures
    # iOS: what starts a program. Apple's SDK marks system() unavailable
    # on iOS (__IOS_PROHIBITED, RubyBuilder::IOSCrossBuild::MISSING), and
    # in the Simulator, where an app's process can start one, it finds
    # none of the system's programs these name (echo, cat, id, ps, sh,
    # sleep, whoami), and the iOS ruby holds no program for RUBY_EXE.
    IOS_PROGRAM = "starts a program, which iOS lets no app do: in the Simulator the app finds none of the system's programs it " \
      "names (echo, cat, id, ps, sh, sleep, whoami), and the iOS ruby holds no ruby program for RUBY_EXE, so it fails with " \
      "Errno::ENOENT or a child's exit status of 127; an example that waits for such a child with WNOHANG fails or passes " \
      "as the child has or hasn't ended yet"

    IOS_LOCALE = "an iOS app starts with no LANG, so its locale's character set, and Ruby's default external encoding with " \
      "it, is US-ASCII (ruby -e read a UTF-8 script as US-ASCII in the app), where these darwin examples expect the UTF-8 " \
      "locale of a Mac's terminal"

    IOS_USER = "getpwuid finds no user for an iOS app's process in the Simulator: Process.euid= raised \"can't find user " \
      "for 502\", and Process.groups Errno::EINVAL, as Libc's getgroups fails when getpwuid finds no user (outfit-rb/patches' " \
      "file-getgroups-failure.patch)"

    IOS = {
      IOS_PROGRAM => [
        "core: File.setuid? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: File.setuid? returns true when the gid bit is set",
        "core: File.sticky? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: File.sticky? returns true if the file has sticky bit set",
        "core: File::Stat#setuid? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: File::Stat#sticky? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: FileTest.setuid? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: FileTest.sticky? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: IO#close on an IO.popen stream sets $?",
        "core: IO#close_read allows subsequent invocation of close",
        "core: IO#close_read closes the read end of a duplex I/O stream",
        "core: IO#close_read closes the stream if it is neither writable nor duplexed",
        "core: IO#close_read does nothing on closed stream",
        "core: IO#close_read does nothing on subsequent invocations",
        "core: IO#close_read raises an IOError if the stream is writable and not duplexed",
        "core: IO#close_write allows subsequent invocation of close",
        "core: IO#close_write closes the stream if it is neither readable nor duplexed",
        "core: IO#close_write closes the write end of a duplex I/O stream",
        "core: IO#close_write does nothing on closed stream",
        "core: IO#close_write does nothing on subsequent invocations",
        "core: IO#close_write flushes and closes the write stream",
        "core: IO#close_write raises an IOError if the stream is readable and not duplexed",
        "core: IO#lineno raises an IOError on a duplexed stream with the read side closed",
        "core: IO#lineno= raises an IOError on a duplexed stream with the read side closed",
        "core: IO#stat can stat pipes",
        "core: IO#stat raises IOError on closed stream",
        "core: IO#stat returns a File::Stat object for the stream",
        "core: IO.popen accepts a path using the chdir: keyword argument",
        "core: IO.popen accepts a path using the chdir: keyword argument and a coercible path",
        "core: IO.popen raises IOError when writing a read-only pipe",
        "core: IO.popen reads a read-only pipe",
        "core: IO.popen reads and writes a read/write pipe",
        "core: IO.popen waits for the child to finish",
        "core: IO.popen with a leading ENV Hash accepts a single String command with a trailing Hash of Process.exec options",
        "core: IO.popen with a leading ENV Hash accepts a single String command with a trailing Hash of Process.exec options, and an IO mode",
        "core: IO.popen writes to a write-only pipe",
        "core: Kernel#` lets the standard error stream pass through to the inherited stderr",
        "core: Kernel#` produces a String in the default external encoding",
        "core: Kernel#` returns the standard output of the executed sub-process",
        "core: Kernel#` sets $? to the exit status of the executed sub-process",
        "core: Kernel#spawn executes the given command",
        "core: Kernel#system does not expand shell variables when given multiples arguments",
        "core: Kernel#system executes the specified command in a subprocess",
        "core: Kernel#system returns false when the command exits with a non-zero exit status",
        "core: Kernel#system returns true when the command exits with a zero exit status",
        "core: Kernel.` tries to convert the given argument to String using #to_str",
        "core: Process.gid returns the correct gid for the user executing this process",
        "core: Process.groups gets an Array of the gids of groups in the supplemental group access list",
        "core: Process.initgroups initializes the supplemental group access list",
        "core: Process.kill accepts a String as signal name",
        "core: Process.kill accepts a Symbol as a signal name",
        "core: Process.kill accepts a signal name with the 'SIG' prefix",
        "core: Process.kill accepts a signal name without the 'SIG' prefix",
        "core: Process.kill accepts an Integer as a signal value",
        "core: Process.kill calls #to_int to coerce the pid to an Integer",
        "core: Process.kill returns the number of processes signaled",
        "core: Process.kill signals multiple processes",
        "core: Process.setproctitle should set the process title",
        "core: Process.spawn closes STDERR in the child if :err => :close",
        "core: Process.spawn defaults :close_others to false",
        "core: Process.spawn executes the given command",
        "core: Process.spawn joins a new process group if pgroup: 0",
        "core: Process.spawn joins a new process group if pgroup: true",
        "core: Process.spawn joins the current process group by default",
        "core: Process.spawn joins the current process if pgroup: false",
        "core: Process.spawn joins the current process if pgroup: nil",
        "core: Process.spawn joins the specified process group if pgroup: pgid",
        "core: Process.spawn redirects STDOUT to the given file descriptor if out: Integer",
        "core: Process.spawn redirects STDOUT to the given file if out: IO",
        "core: Process.spawn redirects STDOUT to the given file if out: String",
        "core: Process.spawn redirects STDOUT to the given file if out: [String name, String mode]",
        "core: Process.spawn redirects both STDERR and STDOUT at the time to the given name",
        "core: Process.spawn redirects both STDERR and STDOUT to the given IO",
        "core: Process.spawn redirects both STDERR and STDOUT to the given file descriptor",
        "core: Process.spawn redirects default file descriptor to itself",
        "core: Process.spawn redirects non-default file descriptor to itself",
        "core: Process.spawn redirects to the wrapped IO using wrapped_io.to_io if out: wrapped_io",
        "core: Process.spawn sets the umask if given the :umask option",
        "core: Process.spawn unsets environment variables whose value is nil",
        "core: Process.spawn uses the current umask by default",
        "core: Process.spawn uses the current working directory as its working directory",
        "core: Process.spawn when passed :chdir calls #to_path to convert the :chdir value",
        "core: Process.spawn when passed :chdir changes to the directory passed for :chdir",
        "core: Process.spawn when passed close_others: false does not close file descriptors >= 3 in the child process if fds are set close_on_exec=false",
        "core: Process.spawn with Integer option keys maps the key to a file descriptor in the child that inherits the file descriptor from the parent specified by the value",
        "core: Process.spawn with a command array calls #to_str to convert the first element to a String",
        "core: Process.spawn with a command array calls #to_str to convert the second element to a String",
        "core: Process.spawn with a command array does not subject the arguments to shell expansion",
        "core: Process.spawn with a command array preserves whitespace in passed arguments",
        "core: Process.spawn with a single argument calls #to_str to convert the argument to a String",
        "core: Process.spawn with a single argument creates an argument array with shell parsing semantics for whitespace",
        "core: Process.spawn with multiple arguments calls #to_str to convert the arguments to Strings",
        "core: Process.spawn with multiple arguments does not subject the arguments to shell expansion",
        "core: Process.spawn with multiple arguments preserves whitespace in passed arguments",
        "core: Process.uid returns the correct uid for the user executing this process",
        "core: Process.wait returns nil when the process has not yet completed and WNOHANG is specified",
        "core: Process.wait2 returns nil if the child process is still running when given the WNOHANG flag",
        "core: Process.waitall with Fiber scheduler waits for each child through the scheduler",
        "language: %x is the same as ``",
        "language: Global variable $0 actually sets the program name",
        "language: `` returns the output of the executed sub-process",
        "library: Etc.getlogin returns the name associated with the current login activity",
        "library: Etc.getpwnam returns a Etc::Passwd struct instance for the given user",
        "library: Open3.popen3 executes a process with a pipe to read stderr",
        "library: Open3.popen3 executes a process with a pipe to read stdout",
        "library: Open3.popen3 executes a process with a pipe to write stdin",
        "library: Open3.popen3 returns in, out, err and a thread waiting the process",
      ],
      IOS_LOCALE => [
        "core: Dir.chdir accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: Dir.chdir accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters when given a block",
        "core: File.readlink accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: File.realpath accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
      ],
      IOS_USER => [
        "core: File.grpowned? takes non primary groups into account",
        "core: File::Stat#grpowned? takes non primary groups into account",
        "core: FileTest.grpowned? takes non primary groups into account",
        "core: Process.euid= sets the effective user id to its own uid if given the username corresponding to its own uid",
      ],
    }.flat_map { |reason, examples| examples.map { |example| [example, reason] } }.to_h.freeze

    # A directory whose launch may run out of time and leave no results,
    # which is then a warning that cites +issue+ and not a failure, for
    # +reason+ (QUARANTINED).
    Quarantine = Data.define(:issue, :reason)

    # The directories of ruby/spec whose launch on a phone, when it runs out
    # of time and leaves no results, doesn't fail the check (the report
    # gives where the app was), by platform, until the cause is known. The
    # directory's results, when it writes them, are judged as every
    # directory's are.
    QUARANTINED = {
      "ios" => {
        "library" => Quarantine.new(
          issue: "outfit-rb/build-tools#76",
          reason: "some launches of library end without MSpec's results after the check's wait, in one CI run and not in the next " \
            "of the same ruby, and MSpec's --timeout never ran in them, so the cause isn't known; the report names the example " \
            "that was starting and the frames of the thread that runs Ruby",
        ),
      },
    }.freeze

    ANDROID_HOME = "Android starts an app's process with no HOME, and the examples' before :each calls ENV[\"HOME\"].chomp"

    ANDROID_DEV = "Android refuses an app's process a listing of /dev: Dir.open raised Errno::EACCES"

    ANDROID_EXEC = "runs a script the example wrote in the app's folders, which an app that targets Android 10 or later can't " \
      "execute (Android 10's behavior changes, \"Removed execute permission for app home directory\"): Errno::EACCES"

    ANDROID_TOOLS = "RbConfig names the NDK's archiver and strip on the computer that built the ruby, and the phone has neither"

    ANDROID_FILES = "the app names its files folder as Android gives it, /data/user/0/PACKAGE, a link to /data/data/PACKAGE: " \
      "$LOAD_PATH names the ruby's folders by the first, and RbConfig by the second"

    ANDROID = {
      ANDROID_HOME => [
        "core: File.expand_path accepts objects that have a #to_path method",
        "core: File.expand_path converts a pathname to an absolute pathname",
        "core: File.expand_path converts a pathname to an absolute pathname, Ruby-Talk:18512",
        "core: File.expand_path converts a pathname to an absolute pathname, using a complete path",
        "core: File.expand_path does not expand ~ENV['USER'] when it's not at the start",
        "core: File.expand_path does not modify a HOME string argument",
        "core: File.expand_path does not modify the string argument",
        "core: File.expand_path does not replace multiple '/' at the beginning of the path",
        "core: File.expand_path expand path with",
        "core: File.expand_path expand_path for common unix path gives a full path",
        "core: File.expand_path expands ../foo with ~/dir as base dir to /path/to/user/home/foo",
        "core: File.expand_path expands /./dir to /dir",
        "core: File.expand_path expands a path when the default external encoding is BINARY",
        "core: File.expand_path expands a path with multi-byte characters",
        "core: File.expand_path expands ~ENV['USER'] to the user's home directory",
        "core: File.expand_path expands ~ENV['USER']/a to a in the user's home directory",
        "core: File.expand_path keeps trailing dots on absolute pathname",
        "core: File.expand_path preserves the encoding of the path",
        "core: File.expand_path raises a TypeError if not passed a String type",
        "core: File.expand_path raises an ArgumentError if the path is not valid",
        "core: File.expand_path raises an Encoding::CompatibilityError if the external encoding is not compatible",
        "core: File.expand_path replaces multiple '/' with a single '/'",
        "core: File.expand_path returns a String when passed a String subclass",
      ],
      ANDROID_DEV => [
        "core: Dir.scan handles character devices",
      ],
      ANDROID_EXEC => [
        "core: Kernel#system executes with `sh` if the command is executable but not binary and there is no shebang",
        "core: Process.spawn uses the passed env['PATH'] to search the executable",
      ],
      ANDROID_TOOLS => [
        "library: RbConfig::CONFIG ['AR'] exists and can be executed",
        "library: RbConfig::CONFIG ['STRIP'] exists and can be executed",
      ],
      ANDROID_FILES => [
        "language: Execution variable $: default $LOAD_PATH entries until sitelibdir included have @gem_prelude_index set",
        "library: RbConfig::CONFIG ['sitelibdir'] is set and is part of $LOAD_PATH",
      ],
    }.flat_map { |reason, examples| examples.map { |example| [example, reason] } }.to_h.freeze
  end
end
