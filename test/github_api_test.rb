# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "../tasks/github_api"

# How CI's scripts ask GitHub's API: again after GitHub fails on its
# side, as it answers 502 now and then, and never again after an answer
# that says the request itself is wrong. A loopback server stands in
# for GitHub, at its paths.
class GitHubAPITest < Minitest::Test
  RUN = "/repos/outfit-rb/build-tools/actions/runs/1"

  def test_asks_again_while_github_fails_on_its_side
    answers = [[502, {}, "Bad Gateway"], [503, {}, "Unavailable"], [200, {}, '{"id":1}']]
    with_server(RUN => -> { answers.shift }) do |server, github|
      assert_equal({ "id" => 1 }, github.get("actions/runs/1"))
      assert_equal 3, server.requests.size
    end
  end

  # A caller that can do without what it asked for tells a 404 from
  # GitHub's failing.
  def test_what_github_doesnt_have_is_an_error_of_its_own_at_once
    { 404 => [GitHubAPI::NotFound, 1], 403 => [GitHubAPI::Error, 1] }.each do |code, (error, asked)|
      with_server(RUN => -> { [code, {}, "{}"] }) do |server, github|
        assert_equal error, assert_raises(GitHubAPI::Error) { github.get("actions/runs/1") }.class
        assert_equal asked, server.requests.size
      end
    end
  end

  def test_gives_up_after_its_attempts_and_says_what_github_answered
    with_server(RUN => [502, {}, "Bad Gateway"]) do |server, github|
      error = assert_raises(GitHubAPI::Error) { github.post("actions/runs/1") }
      assert_includes error.message, "502 for POST"
      assert_includes error.message, "Bad Gateway"
      assert_equal GitHubAPI::ATTEMPTS, server.requests.size
    end
  end

  def test_does_not_ask_again_when_the_request_is_wrong
    with_server(RUN => [403, {}, "rate limit exceeded"]) do |server, github|
      error = assert_raises(GitHubAPI::Error) { github.get("actions/runs/1") }
      assert_includes error.message, "403 for GET"
      assert_equal 1, server.requests.size
    end
  end

  def test_a_list_follows_its_pages_until_one_is_short
    issues = "/repos/outfit-rb/build-tools/issues?state=all&per_page=#{GitHubAPI::PER_PAGE}"
    full = JSON.generate(Array.new(GitHubAPI::PER_PAGE) { |index| { "number" => index } })
    with_server("#{issues}&page=1" => [200, {}, full], "#{issues}&page=2" => [200, {}, '[{"number":50}]']) do |server, github|
      assert_equal (0..50).to_a, github.list("issues", state: "all").map { |issue| issue.fetch("number") }
      assert_equal 2, server.requests.size
    end
  end

  def test_a_post_or_a_patch_sends_its_fields_as_json
    with_server("/repos/outfit-rb/build-tools/issues" => [201, {}, "{}"], "/repos/outfit-rb/build-tools/issues/7" => [200, {}, "{}"]) do |server, github|
      assert_nil github.post("issues", title: "A", body: "B")
      assert_nil github.patch("issues/7", state: "closed")
      assert_nil github.post("issues")
      assert_equal ["POST /repos/outfit-rb/build-tools/issues", "PATCH /repos/outfit-rb/build-tools/issues/7", "POST /repos/outfit-rb/build-tools/issues"], server.calls
      assert_equal ['{"title":"A","body":"B"}', '{"state":"closed"}', ""], server.bodies
    end
  end

  def test_sends_the_token
    with_server(RUN => [200, {}, "{}"]) do |server, github|
      github.get("actions/runs/1")
      assert_equal ["Bearer secret"], server.authorizations
    end
  end

  def test_asks_without_a_login_when_given_no_token
    with_server({ RUN => [200, {}, "{}"] }, { token: nil }) do |server, github|
      github.get("actions/runs/1")
      assert_equal [nil], server.authorizations
    end
  end

  def test_stops_waiting_for_an_answer_after_its_time_limit
    stalled = [200, { "Content-Length" => "10" }, -> (_connection) { sleep 2 }]
    with_server({ RUN => stalled }, { timeout: 0.2 }) do |_, github|
      assert_raises(Net::ReadTimeout) { github.get("actions/runs/1") }
    end
  end

  private def with_server(routes, options = {})
    server = LoopbackServer.new(routes)
    yield server, GitHubAPI.new(repository: "outfit-rb/build-tools", token: "secret", api: server.url(""), pause: 0, **options)
  ensure
    server&.stop
  end
end
