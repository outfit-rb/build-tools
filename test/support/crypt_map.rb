# frozen_string_literal: true

require "yaml"
require_relative "../../tasks/ruby_builder"

# License maps that give a glibc Linux ruby another crypt(3) than this
# repository's does, as a caller's may.
module CryptMap
  # The entries of a map whose opt-in glibc Linux rubies hold libxcrypt.
  LIBXCRYPT = File.expand_path("../fixtures/libxcrypt.yml", __dir__)

  # This repository's map as such a caller's is, with musl's functions in
  # its default rubies alone.
  def self.libxcrypt
    map = YAML.safe_load_file(LicenseAudit::MAP)
    map.fetch("components").find { |entry| entry.fetch("id") == "musl-crypt" }["opt_in"] = false
    map.fetch("components").concat(YAML.safe_load_file(LIBXCRYPT).fetch("components"))
    map
  end

  # Runs its block as with a license map that lists +libxcrypt+ and
  # +musl+'s functions for every ruby, or for none.
  private def with_map(libxcrypt:, musl:)
    answering(RubyBuilder::Linux.singleton_class, :libxcrypt?, libxcrypt) { answering(RubyBuilder::Crypt.singleton_class, :held?, musl) { yield } }
  end

  private def answering(owner, name, answer)
    method = owner.instance_method(name)
    owner.remove_method(name)
    owner.define_method(name) { |*, **| answer }
    yield
  ensure
    owner.remove_method(name)
    owner.define_method(name, method)
  end
end
