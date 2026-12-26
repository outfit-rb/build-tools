# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

# Asks one repository's part of GitHub's REST API, as a workflow's
# steps can, with Net::HTTP alone.
#
# GitHub answers 502 now and then, and to some requests for 100 items a
# page every time. This class asks 50 items a page, follows the pages,
# and asks again after a pause while GitHub fails on its side. The
# vulnerability watch keeps its issues through it.
class GitHubAPI
  # GitHub's API answered something other than success.
  class Error < StandardError; end

  # GitHub answered 404: it has nothing there, which asking again won't
  # change.
  class NotFound < Error; end

  # Items asked for on each page. GitHub allows 100, but on 2026-11-03
  # it answered 502 to every request for 100 of the jobs of a run that
  # had been run again (41596806895), and answered 50 at once.
  PER_PAGE = 50

  # How many times a request is made when GitHub fails on its side (5xx).
  ATTEMPTS = 4

  # The seconds a request may wait, to connect and to be answered.
  TIMEOUT = 15

  # +pause+ is the seconds to wait before the first repeat of a request
  # GitHub failed on its side, doubled for each repeat after it. +timeout+
  # is the seconds a request may wait to connect, and to be answered,
  # before it raises. A +token+ of nil asks without a login, which GitHub
  # answers for a public repository, at a lower rate limit.
  def initialize(repository:, token:, api: "https://api.github.com", pause: 5, timeout: TIMEOUT)
    @repository = repository
    @token = token
    @api = api.delete_suffix("/")
    @pause = pause
    @timeout = timeout
  end

  # The API's answer at +path+, asked again after a pause while GitHub
  # fails on its side.
  def get(path, **query)
    JSON.parse(ask(Net::HTTP::Get, path, **query).body)
  end

  # Every item of every page of the API's answer at +path+, a list,
  # as GitHub lists a repository's issues.
  def list(path, **query)
    items = []
    (1..).each do |page|
      batch = get(path, **query, per_page: PER_PAGE, page:)
      items.concat(batch)
      break items if batch.size < PER_PAGE
    end
  end

  # Posts +fields+ to +path+ as JSON, or no body when there are none,
  # asked again after a pause while GitHub fails on its side.
  def post(path, **fields)
    ask(Net::HTTP::Post, path, fields:)
    nil
  end

  # Changes +fields+ of what is at +path+, asked again after a pause
  # while GitHub fails on its side.
  def patch(path, **fields)
    ask(Net::HTTP::Patch, path, fields:)
    nil
  end

  private def ask(verb, path, fields: {}, **query)
    uri = URI("#{@api}/repos/#{@repository}/#{path}#{"?#{URI.encode_www_form(query)}" unless query.empty?}")
    response = nil
    ATTEMPTS.times do |attempt|
      sleep(@pause * (2 ** (attempt - 1))) if attempt.positive?
      request = verb.new(uri)
      request.body = JSON.generate(fields) unless fields.empty?
      response = request(request)
      break unless response.is_a?(Net::HTTPServerError)
    end
    raise (response.is_a?(Net::HTTPNotFound) ? NotFound : Error), "GitHub's API answered #{response.code} for #{verb::METHOD} #{uri}: #{response.body}" unless response.is_a?(Net::HTTPSuccess)

    response
  end

  private def request(request)
    request["Accept"] = "application/vnd.github+json"
    request["Authorization"] = "Bearer #{@token}" if @token
    request["X-GitHub-Api-Version"] = "2022-11-28"
    uri = request.uri
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: @timeout, read_timeout: @timeout) { |http| http.request(request) }
  end
end
