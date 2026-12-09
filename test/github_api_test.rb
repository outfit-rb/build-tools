# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "../tasks/github_api"

# How CI's scripts ask GitHub's API: again after GitHub fails on its
# side, as it answers 502 now and then, and never again after an answer
# that says the request itself is wrong. A loopback server stands in
# for GitHub, at its paths.
class GitHubAPITest < Minitest::Test
  RUN = "/repos/setdef/Fledge/actions/runs/1"

  def test_asks_again_while_github_fails_on_its_side
    answers = [[502, {}, "Bad Gateway"], [503, {}, "Unavailable"], [200, {}, '{"id":1}']]
    with_server(RUN => -> { answers.shift }) do |server, github|
      assert_equal({ "id" => 1 }, github.get("actions/runs/1"))
      assert_equal 3, server.requests.size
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

  def test_a_delete_says_whether_it_found_what_it_deleted
    with_server(RUN => [204, {}, ""], "/repos/setdef/Fledge/actions/runs/2" => [404, {}, '{"message":"Not Found"}']) do |_, github|
      assert github.delete("actions/runs/1")
      refute github.delete("actions/runs/2")
    end
  end

  def test_a_delete_github_refuses_raises
    with_server(RUN => [403, {}, "Resource not accessible by integration"]) do |_, github|
      error = assert_raises(GitHubAPI::Error) { github.delete("actions/runs/1") }
      assert_includes error.message, "403 for DELETE"
    end
  end

  def test_a_list_follows_its_pages_until_one_is_short
    issues = "/repos/setdef/Fledge/issues?state=all&per_page=#{GitHubAPI::PER_PAGE}"
    full = JSON.generate(Array.new(GitHubAPI::PER_PAGE) { |index| { "number" => index } })
    with_server("#{issues}&page=1" => [200, {}, full], "#{issues}&page=2" => [200, {}, '[{"number":50}]']) do |server, github|
      assert_equal (0..50).to_a, github.list("issues", state: "all").map { |issue| issue.fetch("number") }
      assert_equal 2, server.requests.size
    end
  end

  def test_a_post_or_a_patch_sends_its_fields_as_json
    with_server("/repos/setdef/Fledge/issues" => [201, {}, "{}"], "/repos/setdef/Fledge/issues/7" => [200, {}, "{}"]) do |server, github|
      assert_nil github.post("issues", title: "A", body: "B")
      assert_nil github.patch("issues/7", state: "closed")
      assert_nil github.post("issues")
      assert_equal ["POST /repos/setdef/Fledge/issues", "PATCH /repos/setdef/Fledge/issues/7", "POST /repos/setdef/Fledge/issues"], server.calls
      assert_equal ['{"title":"A","body":"B"}', '{"state":"closed"}', ""], server.bodies
    end
  end

  def test_sends_the_token
    with_server(RUN => [200, {}, "{}"]) do |server, github|
      github.get("actions/runs/1")
      assert_equal ["Bearer secret"], server.authorizations
    end
  end

  def test_a_lightweight_tag_points_straight_to_its_commit
    ref = { object: { type: "commit", sha: "c" * 40 } }
    with_server("/repos/setdef/Fledge/git/ref/tags/v1" => [200, {}, JSON.generate(ref)]) do |_, github|
      assert_equal "c" * 40, github.tag_commit("v1")
    end
  end

  def test_an_annotated_tag_is_followed_to_the_commit_it_tags
    ref = { object: { type: "tag", sha: "a" * 40 } }
    tag = { object: { type: "tag", sha: "b" * 40 } }
    inner = { object: { type: "commit", sha: "c" * 40 } }
    routes = {
      "/repos/setdef/Fledge/git/ref/tags/v2" => [200, {}, JSON.generate(ref)],
      "/repos/setdef/Fledge/git/tags/#{'a' * 40}" => [200, {}, JSON.generate(tag)],
      "/repos/setdef/Fledge/git/tags/#{'b' * 40}" => [200, {}, JSON.generate(inner)],
    }
    with_server(routes) do |_, github|
      assert_equal "c" * 40, github.tag_commit("v2")
    end
  end

  def test_a_tag_that_ends_at_no_commit_raises
    ref = { object: { type: "tree", sha: "d" * 40 } }
    with_server("/repos/setdef/Fledge/git/ref/tags/v3" => [200, {}, JSON.generate(ref)]) do |_, github|
      error = assert_raises(GitHubAPI::Error) { github.tag_commit("v3") }
      assert_includes error.message, "tree, not a commit"
    end
  end

  def test_a_tag_the_repository_lacks_raises
    with_server("/repos/setdef/Fledge/git/ref/tags/v4" => [404, {}, '{"message":"Not Found"}']) do |_, github|
      assert_raises(GitHubAPI::Error) { github.tag_commit("v4") }
    end
  end

  def test_asks_without_a_login_when_given_no_token
    with_server({ RUN => [200, {}, "{}"] }, { token: nil }) do |server, github|
      github.get("actions/runs/1")
      assert_equal [nil], server.authorizations
    end
  end

  def test_stops_waiting_for_an_answer_after_its_time_limit
    stalled = [200, { "Content-Length" => "10" }, ->(_connection) { sleep 2 }]
    with_server({ RUN => stalled }, { timeout: 0.2 }) do |_, github|
      assert_raises(Net::ReadTimeout) { github.get("actions/runs/1") }
    end
  end

  private def with_server(routes, options = {})
    server = LoopbackServer.new(routes)
    yield server, GitHubAPI.new(**{ repository: "setdef/Fledge", token: "secret", api: server.url(""), pause: 0 }, **options)
  ensure
    server&.stop
  end
end
