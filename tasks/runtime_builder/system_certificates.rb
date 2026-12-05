# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

class RuntimeBuilder
  #--
  # SPDX-SnippetBegin
  # SPDX-License-Identifier: BSD-2-Clause
  # SPDX-SnippetCopyrightText: Homebrew contributors
  # SPDX-SnippetCopyrightText: Jeff Dickey
  # SPDX-SnippetComment: Ported from jdx/ruby's libexec/package.rb
  #   (patch_openssl_cert_lookup, and the openssl.rb lines of
  #   bundle_certificates), which jdx/ruby's commit 7cb40f27cb added, as
  #   they stand at ad498b278b97f1c631e3e6db5aafee01ab326901, the commit
  #   of its release 4.1.0-preview1-1. The C and Ruby they write are
  #   unchanged; the port keeps the lists of certificate files and
  #   folders as constants, and raises where jdx/ruby's inreplace would
  #   when the text an edit replaces is gone.
  #++
  # How the Ruby Fledge builds for macOS and glibc Linux finds CA
  # certificates: the computer's own first, as a native program does,
  # and the bundle it carries only on a computer with none, as jdx/ruby's
  # Ruby finds them, which those runtimes took until Fledge built their
  # Ruby. OpenSSL's default file is the first of the computer's bundle
  # files it can read, and its default folder the first of its
  # certificate folders, each at the moment a program asks; and
  # openssl.rb points SSL_CERT_FILE at libexec/cert.pem beside the Ruby
  # only where none of those files exists and neither SSL_CERT_FILE nor
  # SSL_CERT_DIR is set. JDX_RUBY_SSL_CERT_FILE and JDX_RUBY_SSL_CERT_DIR
  # name others, as under jdx/ruby's Ruby.
  module SystemCertificates
    FILES = %w[/etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem /etc/ssl/cert.pem].freeze
    FOLDERS = %w[/etc/ssl/certs /etc/pki/tls/certs].freeze

    # OpenSSL's crypto/x509/x509_def.c, each function as OpenSSL writes
    # it, and as it becomes.
    EDITS = {
      %(#include "internal/e_os.h"\n) => %(#include "internal/e_os.h"\n#include <unistd.h>\n),
      <<~C => <<~C,
        const char *X509_get_default_cert_dir(void)
        {
        #if defined(_WIN32)
            RUN_ONCE(&openssldir_setup_init, do_openssldir_setup);
            return x509_cert_dirptr;
        #else
            return X509_CERT_DIR;
        #endif
        }
      C
        const char *X509_get_default_cert_dir(void)
        {
        #if defined(_WIN32)
            RUN_ONCE(&openssldir_setup_init, do_openssldir_setup);
            return x509_cert_dirptr;
        #else
            const char *jdx_cert_dir = ossl_safe_getenv("JDX_RUBY_SSL_CERT_DIR");
            if (jdx_cert_dir != NULL && jdx_cert_dir[0] != '\\0' && access(jdx_cert_dir, R_OK) == 0)
                return jdx_cert_dir;
            static const char *system_cert_dirs[] = {
                #{FOLDERS.map { |folder| "\"#{folder}\"," }.join("\n        ")}
                NULL
            };
            for (int i = 0; system_cert_dirs[i] != NULL; i++) {
                if (access(system_cert_dirs[i], R_OK) == 0)
                    return system_cert_dirs[i];
            }
            return X509_CERT_DIR;
        #endif
        }
      C
      <<~C => <<~C,
        const char *X509_get_default_cert_file(void)
        {
        #if defined(_WIN32)
            RUN_ONCE(&openssldir_setup_init, do_openssldir_setup);
            return x509_cert_fileptr;
        #else
            return X509_CERT_FILE;
        #endif
        }
      C
        const char *X509_get_default_cert_file(void)
        {
        #if defined(_WIN32)
            RUN_ONCE(&openssldir_setup_init, do_openssldir_setup);
            return x509_cert_fileptr;
        #else
            const char *jdx_cert_file = ossl_safe_getenv("JDX_RUBY_SSL_CERT_FILE");
            if (jdx_cert_file != NULL && jdx_cert_file[0] != '\\0' && access(jdx_cert_file, R_OK) == 0)
                return jdx_cert_file;
            static const char *system_cert_files[] = {
                #{FILES.map { |file| "\"#{file}\"," }.join("\n        ")}
                NULL
            };
            for (int i = 0; system_cert_files[i] != NULL; i++) {
                if (access(system_cert_files[i], R_OK) == 0)
                    return system_cert_files[i];
            }
            return X509_CERT_FILE;
        #endif
        }
      C
    }.freeze

    # What openssl.rb runs before it loads openssl.so.
    OPENSSL_RB = <<~RUBY.chomp
      if ENV["SSL_CERT_FILE"].to_s.empty? && ENV["SSL_CERT_DIR"].to_s.empty?
        jdx_cert_file = ENV["JDX_RUBY_SSL_CERT_FILE"].to_s
        if !jdx_cert_file.empty? && File.exist?(jdx_cert_file)
          ENV["SSL_CERT_FILE"] = jdx_cert_file
        else
          jdx_cert_dir = ENV["JDX_RUBY_SSL_CERT_DIR"].to_s
          ENV["SSL_CERT_DIR"] = jdx_cert_dir if !jdx_cert_dir.empty? && Dir.exist?(jdx_cert_dir)
        end
      end
      if ENV["SSL_CERT_FILE"].to_s.empty? && ENV["SSL_CERT_DIR"].to_s.empty?
        system_certs = %w[
          #{FILES.join("\n    ")}
        ]
        unless system_certs.any? { |f| File.exist?(f) }
          bundled = File.expand_path("../../libexec/cert.pem", RbConfig.ruby)
          ENV["SSL_CERT_FILE"] = bundled if File.exist?(bundled)
        end
      end
      require 'openssl.so'
    RUBY

    # Edits OpenSSL's unpacked +source+ so that its default certificate
    # file and folder are the computer's own.
    def self.edit_openssl(source)
      path = File.join(source, "crypto", "x509", "x509_def.c")
      text = File.read(path)
      EDITS.each do |from, to|
        raise "#{path} no longer holds #{from.lines.first.strip}" unless text.include?(from)

        text = text.sub(from) { to }
      end
      File.write(path, text)
    end

    # Has the openssl.rb in +ruby+ (a Ruby's lib/ruby) fall back on the
    # bundle beside the Ruby before it loads openssl.so.
    def self.edit_ruby(ruby)
      openssl_rb = File.join(ruby, RuntimeBuilder.ruby_abi(ruby), "openssl.rb")
      text = File.read(openssl_rb)
      raise "#{openssl_rb} no longer requires 'openssl.so'" unless text.include?("require 'openssl.so'")

      File.write(openssl_rb, text.sub("require 'openssl.so'", OPENSSL_RB))
    end
  end
  #--
  # SPDX-SnippetEnd
  #++
end
