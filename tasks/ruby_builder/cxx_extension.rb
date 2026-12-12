# frozen_string_literal: true

require "fileutils"

class RubyBuilder
  # A gem's C++ extension in miniature, which the build of a Windows ruby
  # compiles against the finished ruby with mkmf, as gem install compiles
  # one, in the MSYS2 that built its Ruby, and then loads with nothing of
  # MSYS2 on PATH, as a computer without MSYS2 loads it. The build fails
  # unless the extension compiles, links, loads, and throws and catches a
  # C++ exception, so no ruby is archived whose rbconfig.rb names a C++
  # compiler that can't link C++ (WindowsRuby::CXX_OPTIONS), or that lacks
  # the C++ runtime its extensions need (WindowsRuby::CXX_RUNTIME). This
  # is where an ARM64 Windows ruby's C++ is proven: in its build, on CI's
  # ARM64 runner.
  class CxxExtension
    # The extension: std::vector, std::sort, and an exception that
    # std::vector::at throws, which the C++ runtime's unwinder carries to
    # the catch.
    SOURCE = <<~CPP
      #include <ruby.h>
      #include <algorithm>
      #include <stdexcept>
      #include <vector>

      static VALUE median(VALUE self, VALUE numbers) {
        std::vector<double> values;
        for (long i = 0; i < RARRAY_LEN(numbers); i++) values.push_back(NUM2DBL(rb_ary_entry(numbers, i)));
        std::sort(values.begin(), values.end());
        bool empty = false;
        double middle = 0;
        try {
          middle = values.at(values.size() / 2);
        } catch (const std::out_of_range &) {
          empty = true;
        }
        if (empty) rb_raise(rb_eIndexError, "no numbers");
        return DBL2NUM(middle);
      }

      extern "C" void Init_median(void) { rb_define_global_function("median", median, 1); }
    CPP

    EXTCONF = <<~RUBY
      require "mkmf"
      create_makefile("median")
    RUBY

    # What the ruby runs to load the extension and use it.
    USE = <<~'RUBY'
      require "median"
      raise "median([3, 1, 2]) is #{median([3, 1, 2]).inspect}, not 2.0" unless median([3, 1, 2]) == 2.0
      begin
        median([])
        raise "median([]) raised nothing"
      rescue IndexError
        puts "A C++ extension compiled against the ruby loads with nothing of MSYS2 on PATH"
      end
    RUBY

    # What extconf.rb is given on each platform, so that the extension
    # loads on a computer without MSYS2: on x64, the build options that
    # link GCC's C++ runtime into the extension, since the x64 ruby
    # holds none of GCC's C++ runtime DLLs, and an extension that imports
    # them loads only where something else supplies them. On ARM64 the
    # extension imports LLVM's, which the ruby holds.
    OPTIONS = { "x64-mingw-ucrt" => ["--with-ldflags=-static-libgcc -Wl,-Bstatic -lstdc++ -lwinpthread -Wl,-Bdynamic"] }.freeze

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
    # (#environment). Raises when any step fails.
    def check(stage)
      FileUtils.rm_rf(@folder)
      FileUtils.mkdir_p(@folder)
      File.binwrite(File.join(@folder, "median.cpp"), SOURCE)
      File.binwrite(File.join(@folder, "extconf.rb"), EXTCONF)
      ruby = File.join(stage, "bin", "ruby.exe")
      @msys2.run(@msys2.path(ruby), "extconf.rb", *OPTIONS.fetch(@platform, []), chdir: @folder)
      @msys2.run("make", chdir: @folder)
      @builder.run(CxxExtension.environment, ruby, "-I", ".", "-e", USE, chdir: @folder)
    end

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
