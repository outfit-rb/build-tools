# frozen_string_literal: true

# Prints the SHA-256 of the list of Rubies the computer's runtime builds
# kept (RuntimeBuilder::BuiltRuby.folder), one archive's name a line,
# sorted, for CI to key a saved set by; or nothing when it keeps none.
# Each archive is named for the digest of the inputs it was built from,
# so the list says what the folder holds.
#
#   ruby .github/scripts/built_rubies_key.rb
require "digest"
require_relative "../../tasks/download_cache"
require_relative "../../tasks/runtime_builder/built_ruby"

folder = RuntimeBuilder::BuiltRuby.folder
names = Dir.exist?(folder) ? Dir.children(folder).grep(/\.tar\.gz\z/).sort : []
print Digest::SHA256.hexdigest(names.map { |name| "#{name}\n" }.join) unless names.empty?
