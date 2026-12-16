# frozen_string_literal: true

require_relative "download_cache"

# Readies the download cache (DownloadCache.folder) for a GitHub Actions
# job to save, after the job's downloads: removes the files of every
# SHA-256 that no pin in inputs/sources.yml or inputs/phones.yml names
# any more, then writes files=DIGEST, the SHA-256 of the list of files
# left (DownloadCache#digest), to GITHUB_OUTPUT. DIGEST is empty when the
# folder holds nothing. It runs only in a GitHub Actions job, so it never
# prunes a developer's own cache, which the builds of other commits
# share. .github/scripts/download_cache_key.rb makes the call.
class DownloadCacheKey
  # The files of inputs/ whose SHA-256s the downloads are kept for.
  PINS = %w[sources.yml phones.yml].freeze

  # The words that end a call outside a GitHub Actions job.
  REFUSAL = "download_cache_key: only for a GitHub Actions job, which sets GITHUB_ACTIONS and GITHUB_OUTPUT"

  # A key for +cache+ (default: the folder +env+ names), pruned to the
  # pins in the +root+ folder's inputs/, in the job +env+ describes.
  def initialize(env: ENV, root: File.expand_path("..", __dir__), cache: DownloadCache.new(DownloadCache.folder(env)))
    @env = env
    @root = root
    @cache = cache
  end

  # Prunes the cache and writes its key to GITHUB_OUTPUT, after the
  # job's other outputs. Aborts, touching nothing, outside a GitHub
  # Actions job.
  def call
    abort REFUSAL unless @env["GITHUB_ACTIONS"] == "true" && @env["GITHUB_OUTPUT"]

    @cache.prune(pinned)
    File.write(@env.fetch("GITHUB_OUTPUT"), "files=#{@cache.digest}\n", mode: "a")
  end

  private def pinned
    PINS.sum("") { |name| File.read(File.join(@root, "inputs", name)) }.scan(/\b\h{64}\b/)
  end
end
