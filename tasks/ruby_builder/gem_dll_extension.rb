# frozen_string_literal: true

require_relative "miniature_extension"
require_relative "../../lib/outfit/binary"

class RubyBuilder
  # A gem's C extension in miniature (MiniatureExtension), compiled
  # against MSYS2's zlib and libffi, as rugged's and ffi's are, so that it
  # imports libz-1.dll and libffi-8.dll (WindowsRuby::GEM_DLLS). Loaded
  # with nothing of MSYS2 on PATH, it finds them only where the ruby holds
  # them, so no ruby is archived whose DLLs for gems no extension finds.
  class GemDllExtension < MiniatureExtension
    # The extension: one function that calls each library.
    SOURCE = <<~C
      #include <ruby.h>
      #include <zlib.h>
      #include <ffi.h>

      static VALUE gem_dll_versions(VALUE self) {
        return rb_ary_new_from_args(2, rb_str_new_cstr(zlibVersion()), rb_str_new_cstr(ffi_get_version()));
      }

      void Init_gem_dlls(void) { rb_define_global_function("gem_dll_versions", gem_dll_versions, 0); }
    C

    EXTCONF = <<~RUBY
      require "mkmf"
      have_library("z", "zlibVersion", "zlib.h") or abort "zlib.h or libz is missing"
      have_library("ffi", "ffi_get_version", "ffi.h") or abort "ffi.h or libffi is missing"
      create_makefile("gem_dlls")
    RUBY

    # What the ruby runs to load the extension and use it.
    USE = <<~'RUBY'
      require "gem_dlls"
      zlib, libffi = gem_dll_versions
      puts "An extension that imports libz-1.dll (zlib #{zlib}) and libffi-8.dll (libffi #{libffi}) loads with nothing of MSYS2 on PATH"
    RUBY

    # +readers+ are the Outfit::Binary::Readers that read the compiled
    # extension's imports.
    def initialize(readers:, **)
      super(**)
      @readers = readers
    end

    def files = { "gem_dlls.c" => SOURCE, "extconf.rb" => EXTCONF }
    def options = []
    def use = USE

    # Raises unless the compiled extension imports each of
    # WindowsRuby::GEM_DLLS: one that linked a library statically would
    # load wherever the ruby holds that library's DLL.
    def compiled
      path = File.join(@folder, "gem_dlls.so")
      needed = Outfit::Binary.read([path], readers: @readers).fetch(path).needed.map(&:downcase)
      missing = WindowsRuby::GEM_DLLS.reject { |dll| needed.include?(dll.downcase) }
      raise "#{path} imports no #{missing.join(' or ')}, so loading it would prove nothing of it" unless missing.empty?
    end
  end
end
