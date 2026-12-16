# frozen_string_literal: true

# Readies the download cache for CI to save, after a job's downloads
# (DownloadCacheKey), and writes the key to save it by to GITHUB_OUTPUT.
#
#   ruby .github/scripts/download_cache_key.rb
require_relative "../../tasks/download_cache_key"

DownloadCacheKey.new.call
