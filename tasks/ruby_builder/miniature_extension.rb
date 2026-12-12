# frozen_string_literal: true

require "fileutils"

class RubyBuilder
  # A gem's native extension in miniature, which the build of a Windows
  # ruby compiles against the finished ruby with mkmf, as gem install
  # compiles one, in the MSYS2 that built its Ruby, and then loads with
  # nothing of MSYS2 on PATH, as a computer without MSYS2 loads it. The
  # build fails unless the extension compiles, links, and loads, and the
  # code that uses it succeeds. This is where an ARM64 Windows ruby's
  # extensions are proven: in its build, on CI's ARM64 runner. Each
  # subclass gives the extension's #files, what its extconf.rb is given
  # (#options), and the code the ruby runs to load and use it (#use), and
  # may check what was compiled before it is loaded (#compiled).
  class MiniatureExtension
    # +msys2+ is the Msys2 that built the Ruby, whose compilers and make
    # compile the extension in the folder +folder+, for the platform
    # +platform+ names.
    def initialize(builder:, msys2:, folder:, platform:)
      @builder = builder
      @msys2 = msys2
      @folder = folder
      @platform = platform
    end

    # Compiles the extension against the ruby at +stage+, and loads it
    # with the ruby in a process whose environment has nothing of MSYS2
    # (MiniatureExtension.environment). Raises when any step fails.
    def check(stage)
      FileUtils.rm_rf(@folder)
      FileUtils.mkdir_p(@folder)
      files.each { |name, text| File.binwrite(File.join(@folder, name), text) }
      ruby = File.join(stage, "bin", "ruby.exe")
      @msys2.run(@msys2.path(ruby), "extconf.rb", *options, chdir: @folder)
      @msys2.run("make", chdir: @folder)
      compiled
      @builder.run(MiniatureExtension.environment, ruby, "-I", ".", "-e", use, chdir: @folder)
    end

    # Raises when what make compiled can't prove what the extension is
    # for. Nothing to check here.
    def compiled = nil

    # The environment of a computer without MSYS2: PATH holds only
    # Windows' own folders under +system_root+, and no variable a compiler
    # or Ruby reads is set (Msys2::BUILD_VARIABLES). Windows still looks
    # for an extension's DLLs in the folder of the program that loads it,
    # the ruby's bin.
    def self.environment(system_root = ENV.fetch("SystemRoot", "C:/Windows"))
      {
        **Msys2::BUILD_VARIABLES.to_h { |name| [name, nil] },
        "PATH" => [File.join(system_root, "System32"), system_root].join(File::PATH_SEPARATOR),
      }
    end
  end
end
