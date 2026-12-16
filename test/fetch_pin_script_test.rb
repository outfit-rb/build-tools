# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/task_script"

# `ruby .github/scripts/fetch_pin.rb KEY...`, which rubies.yml and
# glibc-ruby.sh run to download a pinned input and read its path from
# the script's output. A download needs the network, so these tests ask
# for what inputs/sources.yml doesn't pin.
class FetchPinScriptTest < Minitest::Test
  parallelize_me!

  def test_it_says_which_keys_lead_to_no_pin_and_prints_no_path
    out, err, status = TaskScript.run("fetch_pin.rb", "manylinux-ruby", "platforms", "no-such-platform", folder: ".github/scripts")

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_equal "no pin at manylinux-ruby platforms no-such-platform in inputs/sources.yml\n", err
  end
end
