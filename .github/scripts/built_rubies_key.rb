# frozen_string_literal: true

# Prints the SHA-256 of the list of Rubies the computer's runtime builds
# kept (RuntimeBuilder::BuiltRuby.folder), for CI to key a saved set by;
# or nothing when it keeps none. A line holds one archive's name and the
# SHA-256 its record beside it holds, sorted by name. The name holds the
# digest of the inputs the archive was built from, and the record says
# which build of those inputs it is, so a Ruby compiled again under a name
# already kept gives a new key.
#
#   ruby .github/scripts/built_rubies_key.rb
require "digest"
require_relative "../../tasks/download_cache"
require_relative "../../tasks/runtime_builder/built_ruby"

folder = RuntimeBuilder::BuiltRuby.folder
names = Dir.exist?(folder) ? Dir.children(folder).grep(/\.tar\.gz\z/).sort : []
lines = names.map do |name|
  record = File.join(folder, "#{name}.sha256")
  "#{name} #{File.file?(record) ? File.read(record).strip : ''}\n"
end
print Digest::SHA256.hexdigest(lines.join) unless names.empty?
