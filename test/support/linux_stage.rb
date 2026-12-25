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
  # +libxcrypt+ false, the ruby holds musl's hash functions in place of
  # libxcrypt, as a default ruby does.
  def self.write(root, libxcrypt: true)
    rust = LicenseEvidence.of("rust-std-macos-linux")
    musl = LicenseEvidence.of("musl-crypt") unless libxcrypt
    {
      "lib/libruby.so.4.1.0" => Binaries.elf(needed: [*("libcrypt.so.2" if libxcrypt), "libc.so.6"], payload: "#{RubySourcePin.revision} #{rust} #{musl} GCC: ("),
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

  # The pins of the libraries whose source an opt-in ruby's source bundle
  # holds.
  BUNDLED = %w[libxcrypt gmp].freeze

  # A builder of +name+'s ruby, or with +opt_in+ its opt-in ruby, whose
  # pins name files in a download cache in +folder+, so that it downloads
  # nothing: a tarball of Ruby's source (RubySourceTarball), from which
  # its notices take Ruby's LEGAL, and a stand-in for each source in
  # BUNDLED.
  def self.builder(name, folder, opt_in: false, **)
    sources, downloads = RubySourceTarball.write(folder)
    stand_in(sources, downloads, folder)
    RubyBuilder.new(platform: Outfit::Platform.find(name), sources:, downloads:, opt_in:, **)
  end

  # Points each pin of +sources+ in BUNDLED at a small file added to the
  # cache +downloads+, and leaves its version, which the license map
  # names too.
  def self.stand_in(sources, downloads, folder)
    pins = YAML.safe_load_file(sources)
    BUNDLED.each do |pin|
      File.binwrite(file = File.join(folder, "#{pin}.tar.xz"), "pretend #{pin}")
      url = "https://example.invalid/#{pin}.tar.xz"
      sha256 = Digest::SHA256.file(file).hexdigest
      DownloadCache.new(downloads).add(file, url, sha256)
      pins[pin] = { "version" => pins.fetch(pin).fetch("version"), "url" => url, "sha256" => sha256 }
    end
    File.write(sources, YAML.dump(pins))
  end
  private_class_method :stand_in
end
