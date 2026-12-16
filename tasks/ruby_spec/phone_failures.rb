# frozen_string_literal: true

module RubySpec
  # The examples that fail on a phone's ruby in its app, each with the
  # reason it fails there (RubySpec::FAILING holds them by platform).
  module PhoneFailures
    # iOS: what starts a program. An app on an iPhone gets EPERM from fork,
    # posix_spawn, and execve (outfit-rb/build-tools#82), and Apple's SDK
    # marks system() unavailable on iOS (__IOS_PROHIBITED,
    # RubyBuilder::IOSCrossBuild::MISSING). The iOS ruby is built without
    # fork, so Ruby starts a program with a spawn that fails with
    # Errno::EPERM (outfit-rb/patches' process-spawn-without-system.patch),
    # or with the C library's popen, which the Simulator lets run the Mac's
    # shell, whose PATH holds none of the system's programs the examples
    # run (echo, cat, id, ps, sh, sleep, whoami), and the iOS ruby has no
    # program for RUBY_EXE.
    IOS_PROGRAM = "starts a program, which no app on an iPhone can do: Process.spawn raises Errno::EPERM, whatever the " \
      "command, so an example that expects Errno::ENOENT or Errno::EACCES gets Errno::EPERM, and Kernel#system returns nil; " \
      "IO.popen and backticks run the command in a shell that finds none of the system's programs it runs (echo, cat, id, " \
      "ps, sh, sleep, whoami), with exit status 127 and without raising, and the iOS ruby has no ruby program for RUBY_EXE"

    IOS_FORK = "calls fork, which an app on an iPhone gets EPERM from, so the iOS ruby is built without it and raises " \
      "NotImplementedError"

    IOS_POPEN_PID = "reads the pid of an IO.popen stream, which is nil because the iOS ruby, built without fork, starts the " \
      "command with the C library's popen, which gives Ruby no pid"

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
        "core: IO#close_read does nothing on subsequent invocations",
        "core: IO#close_write does nothing on subsequent invocations",
        "core: IO#close_write flushes and closes the write stream",
        "core: IO.popen accepts a path using the chdir: keyword argument",
        "core: IO.popen accepts a path using the chdir: keyword argument and a coercible path",
        "core: IO.popen reads and writes a read/write pipe",
        "core: IO.popen waits for the child to finish",
        "core: IO.popen with a leading ENV Hash accepts a single String command with a trailing Hash of Process.exec options",
        "core: IO.popen with a leading ENV Hash accepts a single String command with a trailing Hash of Process.exec options, and an IO mode",
        "core: IO.popen writes to a write-only pipe",
        "core: Kernel#` lets the standard error stream pass through to the inherited stderr",
        "core: Kernel#` raises an Errno::ENOENT if the command is not executable",
        "core: Kernel#spawn executes the given command",
        "core: Kernel#system does not expand shell variables when given multiples arguments",
        "core: Kernel#system executes the specified command in a subprocess",
        "core: Kernel#system executes with `sh` if the command contains shell characters",
        "core: Kernel#system executes with `sh` if the command is executable but not binary and there is no shebang",
        "core: Kernel#system expands shell variables when given a single string argument",
        "core: Kernel#system ignores SHELL env var and always uses `sh`",
        "core: Kernel#system raises Errno::ENOENT when `exception: true` is given and the specified command does not exist",
        "core: Kernel#system raises RuntimeError when `exception: true` is given and the command exits with a non-zero exit status",
        "core: Kernel#system returns false when the command exits with a non-zero exit status",
        "core: Kernel#system returns true when the command exits with a zero exit status",
        "core: Kernel#system with Fiber scheduler raises TypeError when the scheduler's process_wait does not return a Process::Status",
        "core: Process#last_status returns the status of the last executed child process in the current thread",
        "core: Process.gid returns the correct gid for the user executing this process",
        "core: Process.groups gets an Array of the gids of groups in the supplemental group access list",
        "core: Process.kill accepts a String as signal name",
        "core: Process.kill accepts a Symbol as a signal name",
        "core: Process.kill accepts a signal name with the 'SIG' prefix",
        "core: Process.kill accepts a signal name without the 'SIG' prefix",
        "core: Process.kill accepts an Integer as a signal value",
        "core: Process.kill calls #to_int to coerce the pid to an Integer",
        "core: Process.kill returns the number of processes signaled",
        "core: Process.kill signals multiple processes",
        "core: Process.setproctitle should set the process title",
        "core: Process.spawn calls #to_hash to convert the environment",
        "core: Process.spawn calls #to_str to convert the environment keys",
        "core: Process.spawn calls #to_str to convert the environment values",
        "core: Process.spawn closes STDERR in the child if :err => :close",
        "core: Process.spawn defaults :close_others to false",
        "core: Process.spawn does not unset environment variables included in the environment hash",
        "core: Process.spawn does not unset other environment variables when given a false :unsetenv_others option",
        "core: Process.spawn executes the given command",
        "core: Process.spawn joins a new process group if pgroup: 0",
        "core: Process.spawn joins a new process group if pgroup: true",
        "core: Process.spawn joins the current process group by default",
        "core: Process.spawn joins the current process if pgroup: false",
        "core: Process.spawn joins the current process if pgroup: nil",
        "core: Process.spawn joins the specified process group if pgroup: pgid",
        "core: Process.spawn raises an Errno::EACCES or Errno::EISDIR when passed a directory",
        "core: Process.spawn raises an Errno::EACCES when the file does not have execute permissions",
        "core: Process.spawn raises an Errno::EACCES when the path is a directory",
        "core: Process.spawn raises an Errno::ENOENT for an empty string",
        "core: Process.spawn raises an Errno::ENOENT if the command does not exist",
        "core: Process.spawn raises an Errno::ENOENT if the file does not exist",
        "core: Process.spawn raises an Errno::ENOENT when a non-executable file is found in PATH",
        "core: Process.spawn redirects STDERR to child STDOUT if :err => [:child, :out]",
        "core: Process.spawn redirects STDERR to the given file descriptor if err: IO",
        "core: Process.spawn redirects STDERR to the given file descriptor if err: Integer",
        "core: Process.spawn redirects STDERR to the given file if err: String",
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
        "core: Process.spawn sets environment variables in the child environment",
        "core: Process.spawn sets the umask if given the :umask option",
        "core: Process.spawn unsets environment variables whose value is nil",
        "core: Process.spawn unsets other environment variables when given a true :unsetenv_others option",
        "core: Process.spawn uses the current umask by default",
        "core: Process.spawn uses the current working directory as its working directory",
        "core: Process.spawn uses the passed env['PATH'] to search the executable",
        "core: Process.spawn when passed :chdir calls #to_path to convert the :chdir value",
        "core: Process.spawn when passed :chdir changes to the directory passed for :chdir",
        "core: Process.spawn when passed close_others: false closes file descriptors >= 3 in the child process because they are set close_on_exec by default",
        "core: Process.spawn when passed close_others: false does not close file descriptors >= 3 in the child process if fds are set close_on_exec=false",
        "core: Process.spawn when passed close_others: true closes file descriptors >= 3 in the child process even if fds are set close_on_exec=false",
        "core: Process.spawn with Integer option keys maps the key to a file descriptor in the child that inherits the file descriptor from the parent specified by the value",
        "core: Process.spawn with a command array calls #to_ary to convert the argument to an Array",
        "core: Process.spawn with a command array calls #to_str to convert the first element to a String",
        "core: Process.spawn with a command array calls #to_str to convert the second element to a String",
        "core: Process.spawn with a command array does not subject the arguments to shell expansion",
        "core: Process.spawn with a command array preserves whitespace in passed arguments",
        "core: Process.spawn with a command array uses the first element as the command name and the second as the argv[0] value",
        "core: Process.spawn with a single argument calls #to_str to convert the argument to a String",
        "core: Process.spawn with a single argument creates an argument array with shell parsing semantics for whitespace",
        "core: Process.spawn with a single argument subjects the specified command to shell expansion",
        "core: Process.spawn with multiple arguments calls #to_str to convert the arguments to Strings",
        "core: Process.spawn with multiple arguments does not subject the arguments to shell expansion",
        "core: Process.spawn with multiple arguments preserves whitespace in passed arguments",
        "core: Process.uid returns the correct uid for the user executing this process",
        "core: Process.wait always accepts flags=0",
        "core: Process.wait coerces the pid to an Integer",
        "core: Process.wait returns its child pid",
        "core: Process.wait returns nil when the process has not yet completed and WNOHANG is specified",
        "core: Process.wait sets $? to a Process::Status",
        "core: Process.wait waits for a child whose process group ID is that of the calling process",
        "core: Process.wait waits for a specific child if a pid is given",
        "core: Process.wait waits for any child process if no pid is given",
        "core: Process.wait2 returns nil if the child process is still running when given the WNOHANG flag",
        "core: Process.waitall waits for all children and returns an array of pid/status pairs",
        "core: Process.waitall with Fiber scheduler waits for each child through the scheduler",
        "core: Process::Status.wait always accepts flags=0",
        "core: Process::Status.wait coerces the pid to an Integer",
        "core: Process::Status.wait returns a status with its child pid",
        "core: Process::Status.wait should not change the value of $?",
        "core: Process::Status.wait should not set $? to the Process::Status",
        "core: Process::Status.wait waits for a child whose process group ID is that of the calling process",
        "core: Process::Status.wait waits for a specific child if a pid is given",
        "core: Process::Status.wait waits for any child process if no pid is given",
        "language: Global variable $0 actually sets the program name",
        "library: Etc.getlogin returns the name associated with the current login activity",
        "library: Etc.getpwnam returns a Etc::Passwd struct instance for the given user",
        "library: Open3.popen3 executes a process with a pipe to read stderr",
        "library: Open3.popen3 executes a process with a pipe to read stdout",
        "library: Open3.popen3 executes a process with a pipe to write stdin",
        "library: Open3.popen3 returns in, out, err and a thread waiting the process",
      ],
      IOS_FORK => [
        "core: IO.popen starts returns a forked process if the command is -",
      ],
      IOS_POPEN_PID => [
        "core: IO#pid returns the ID of a process associated with stream",
      ],
    }.flat_map { |reason, examples| examples.map { |example| [example, reason] } }.to_h.freeze

    ANDROID_DEV = "Android refuses an app's process a listing of /dev: Dir.open raised Errno::EACCES"

    ANDROID_EXEC = "runs a script the example wrote in the app's folders, which an app that targets Android 10 or later can't " \
      "execute (Android 10's behavior changes, \"Removed execute permission for app home directory\"): Errno::EACCES"

    ANDROID_TOOLS = "RbConfig names the NDK's archiver and strip on the computer that built the ruby, and the phone has neither"

    ANDROID = {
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
    }.flat_map { |reason, examples| examples.map { |example| [example, reason] } }.to_h.freeze
  end
end
