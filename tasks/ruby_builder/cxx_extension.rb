# frozen_string_literal: true

require_relative "miniature_extension"

class RubyBuilder
  # A gem's C++ extension in miniature (MiniatureExtension). The build
  # fails unless it compiles, links, loads, and throws and catches a C++
  # exception, so no ruby is archived whose rbconfig.rb names a C++
  # compiler that can't link C++ (WindowsRuby::CXX_OPTIONS), or that lacks
  # the C++ runtime its extensions need (WindowsRuby::CXX_RUNTIME).
  class CxxExtension < MiniatureExtension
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

    def files = { "median.cpp" => SOURCE, "extconf.rb" => EXTCONF }
    def options = OPTIONS.fetch(@builder.platform.name, [])
    def use = USE
  end
end
