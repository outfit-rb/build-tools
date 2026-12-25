# frozen_string_literal: true

# SPDX-FileComment: Adapted from test/license_audit_test.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "fileutils"
require "rubygems/package"
require "tmpdir"
require "yaml"
require_relative "binaries"
require_relative "ca_bundles"
require_relative "license_evidence"
require_relative "ruby_source_pin"
require_relative "ruby_source_tarball"
require_relative "../../tasks/license_audit"

# A small ruby tree shaped like a Linux ruby, built from real (minimal)
# ELF files and gem specifications, which a test of the license audit
# writes into a folder of its own before each test.
module LicenseAuditTree
  # The Rust and the OpenSSL that Outfit's build of Ruby, which the glibc
  # Linux rubies take, compiles in.
  RUST = LicenseEvidence.of("rust-std-macos-linux")

  # What musl's hash functions and GMP leave in the files that hold them.
  MUSL = LicenseEvidence.of("musl-crypt")
  GMP_EVIDENCE = LicenseEvidence.of("gmp")

  # The revision the license audit looks for in a Ruby Outfit built.
  REVISION = RubySourcePin.revision
  OPENSSL = YAML.safe_load_file(File.expand_path("../../inputs/sources.yml", __dir__)).dig("musl-ruby", "openssl", "version")
  ARCH = "lib/ruby/4.1.0+5/x86_64-linux"

  # Ruby's LEGAL, as the notices are given it.
  LEGAL = RubySourceTarball::LEGAL
  ORIGIN = LicenseAudit::Origin.new(repository: LicenseAudit::Origin::OUTFIT, commit: "5d14416a")

  def setup
    @tree = Dir.mktmpdir("license-audit")
    write("lib/libruby.so.4.1.0", Binaries.elf(needed: %w[libgmp.so.10 libm.so.6 libc.so.6 ld-linux-x86-64.so.2],
      payload: "ruby 4.1.0preview1 (revision #{REVISION}) #{RUST} #{MUSL} GCC: (Ubuntu 13.3.0)"))
    write("lib/libgmp.so.10", Binaries.elf(needed: %w[libc.so.6], payload: "#{GMP_EVIDENCE}GNU MP: Cannot allocate memory"))
    write("#{ARCH}/openssl.so", Binaries.elf(needed: %w[libc.so.6], payload: "OpenSSL #{OPENSSL} /etc/pki/tls/certs/ca-bundle.crt"))
    write("lib/ruby/4.1.0+5/set.rb", "class Set; end\n")
    write("libexec/cert.pem", CaBundles.pinned)
    write_gem("csv", "3.3.5", ["Ruby", "BSD-2-Clause"])
  end

  def teardown
    FileUtils.rm_rf([@tree, "#{@tree}-licenses.yml"]) if @tree
  end

  def write(path, content)
    full = File.join(@tree, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
  end

  # Writes the gem's specification and, unless it is +default+, a gem
  # whose code Ruby's library holds, its folder with a license file,
  # unless +license_file+ is false.
  def write_gem(name, version, licenses, executables: [], license_file: true, default: false)
    spec = Gem::Specification.new do |gem|
      gem.name = name
      gem.version = version
      gem.summary = name
      gem.authors = ["someone"]
      gem.licenses = licenses
      gem.executables = executables
    end
    write("lib/ruby/gems/4.1.0+5/specifications/#{'default/' if default}#{name}-#{version}.gemspec", spec.to_ruby)
    return if default

    write("lib/ruby/gems/4.1.0+5/gems/#{name}-#{version}/lib/#{name}.rb", "module #{name.capitalize}; end\n")
    write("lib/ruby/gems/4.1.0+5/gems/#{name}-#{version}/LICENSE.txt", "#{licenses.join(' or ')}\n") if license_file
  end
end
