# frozen_string_literal: true

require "fileutils"
require_relative "miniature_extension"

class RubyBuilder
  # A gem's C extension in miniature (MiniatureExtension), compiled and
  # loaded with a copy of the finished ruby in a folder whose path has a
  # space, as a person's folder can have. mkmf passes the ruby's folders to
  # a shell, and quotes the ones it adds itself, but not one in a flag that
  # rbconfig.rb records, so no ruby is archived whose recorded flags a
  # space breaks (RubyArchive#relocate).
  #
  # An opt-in ruby made of the default ruby's files (DefaultCopy) is not
  # checked again: the default ruby's build checked those files.
  class SpacedExtension < MiniatureExtension
    SOURCE = <<~C
      #include <ruby.h>

      static VALUE spaced(VALUE self) { return rb_str_new_cstr("loaded"); }

      void Init_spaced(void) { rb_define_global_function("spaced", spaced, 0); }
    C

    # mkmf runs have_func's link with the ruby's folders as they are, and
    # escapes each space of them in the Makefile, where an unquoted flag
    # works. So create_makefile alone would pass in a ruby that fails the
    # first check of a gem's extconf.rb. A ruby that took its folders from
    # elsewhere would prove nothing, so that fails first.
    EXTCONF = <<~'RUBY'
      require "mkmf"
      libdir = RbConfig::CONFIG["libdir"]
      abort "the ruby's libdir is #{libdir}, whose path has no space" unless libdir.include?(" ")
      have_func("rb_str_new_cstr", "ruby.h") or abort "mkmf can't link against the ruby in #{libdir}"
      create_makefile("spaced")
    RUBY

    # What the ruby runs to load the extension and use it.
    USE = <<~'RUBY'
      require "spaced"
      puts "An extension compiled against the ruby in a folder with a space in its path is #{spaced}"
    RUBY

    # Checks the extension (MiniatureExtension#check) with a copy of the
    # ruby at +stage+, which it removes once the extension has loaded.
    def check(stage)
      parent = "#{@folder} ruby"
      FileUtils.rm_rf(parent)
      FileUtils.mkdir_p(parent)
      FileUtils.cp_r(stage, parent)
      super(File.join(parent, File.basename(stage)))
      FileUtils.rm_rf(parent)
    end

    def files = { "spaced.c" => SOURCE, "extconf.rb" => EXTCONF }
    def options = []
    def use = USE
  end
end
