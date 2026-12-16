# frozen_string_literal: true

require "fileutils"
require_relative "binaries"
require_relative "ca_bundles"
require_relative "license_evidence"
require_relative "ruby_source_pin"
require_relative "ruby_source_tarball"
require_relative "../../tasks/ruby_builder"

# A small Linux ruby made of real (small) ELF files, shaped like the one
# the Linux recipe stages, which a tool here must read, and builders
# whose Ruby pin names a tarball of Ruby's source kept in a folder of the
# test's.
module LinuxStage
  # Writes into +root+ the files of such a ruby, and returns +root+. With
  # +libxcrypt+ false, the ruby holds no libxcrypt, as a default ruby
  # doesn't.
  def self.write(root, libxcrypt: true)
    rust = LicenseEvidence.of("rust-std-macos-linux")
    {
      "lib/libruby.so.4.1.0" => Binaries.elf(needed: [*("libcrypt.so.2" if libxcrypt), "libc.so.6"], payload: "#{RubySourcePin.revision} #{rust} GCC: ("),
      "bin/ruby" => Binaries.elf(needed: %w[libc.so.6], payload: "GCC: ("),
      "lib/libcrypt.so.2" => (Binaries.elf(needed: %w[libc.so.6], payload: "XCRYPT_4.4\0yescrypt-ROMhash") if libxcrypt),
      "lib/ruby/4.0.0/set.rb" => "class Set; end\n",
      "lib/ruby/4.0.0/openssl.rb" => "system_certs = %w[#{LicenseEvidence.of('jdx-ruby-certificates')}]\n",
      "libexec/cert.pem" => CaBundles.pinned,
    }.compact.each do |path, bytes|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.binwrite(File.join(root, path), bytes)
    end
    File.symlink("libruby.so.4.1.0", File.join(root, "lib", "libruby.so.4.1"))
    root
  end

  # A builder of +name+'s ruby, or with +opt_in+ its opt-in ruby, whose
  # Ruby pin names a tarball of Ruby's source in a download cache in
  # +folder+ (RubySourceTarball), from which its notices take Ruby's LEGAL.
  def self.builder(name, folder, opt_in: false, **)
    sources, downloads = RubySourceTarball.write(folder)
    RubyBuilder.new(platform: Outfit::Platform.find(name), sources:, downloads:, opt_in:, **)
  end
end
