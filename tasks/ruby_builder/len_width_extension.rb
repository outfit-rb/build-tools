# frozen_string_literal: true

require_relative "miniature_extension"

class RubyBuilder
  # A gem's C extension in miniature (MiniatureExtension), compiled as the
  # gems published compiled for Ruby 4.1 on Windows are: rake-compiler-dock
  # compiles them against Rubies built with -DSIZEOF_RB_LEN_T=8, so that
  # rb_len_t, the type of String and Array lengths, is 64 bits in them
  # whatever it is in the ruby that loads them. Ruby's configure makes it
  # 32 bits on MinGW, and outfit-rb/patches' configure-windows-len-64-bits
  # makes it 64. Ruby loads an extension of the other width with no error,
  # and gives it wrong lengths, so no ruby is archived in which this one
  # gets them.
  class LenWidthExtension < MiniatureExtension
    # The extension: where Ruby writes a range's first index and length
    # through pointers. Each starts with every bit set, so that a ruby
    # that writes 32 bits leaves the upper half wrong on every run, not
    # only when the stack held something there.
    SOURCE = <<~C
      #include <ruby.h>

      static VALUE range_in(VALUE self, VALUE range, VALUE array) {
        rb_len_t first = -1, length = -1;
        rb_range_beg_len(range, &first, &length, RARRAY_LEN(array), 1);
        return rb_ary_new_from_args(2, LEN2NUM(first), LEN2NUM(length));
      }

      void Init_len_width(void) { rb_define_global_function("range_in", range_in, 2); }
    C

    EXTCONF = <<~RUBY
      require "mkmf"
      $CPPFLAGS << " -DSIZEOF_RB_LEN_T=8"
      create_makefile("len_width")
    RUBY

    # What the ruby runs to load the extension and use it.
    USE = <<~'RUBY'
      require "len_width"
      found = range_in(-7..-3, [*1..50])
      unless found == [43, 5]
        raise "an extension compiled with a 64-bit rb_len_t, as gems precompiled for Ruby 4.1 are, got #{found} from " \
          "rb_range_beg_len, not [43, 5]: the ruby's rb_len_t is not 64 bits"
      end

      puts "An extension compiled with a 64-bit rb_len_t gets right lengths"
    RUBY

    def files = { "len_width.c" => SOURCE, "extconf.rb" => EXTCONF }
    def options = []
    def use = USE
  end
end
