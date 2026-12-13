# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/task_script"

# `ruby tasks/rbs_parity.rb`, which rake rbs:parity runs: it loads every
# file of the library folders and says whether the signatures agree with
# what they defined.
class RbsParityScriptTest < Minitest::Test
  parallelize_me!

  def setup
    @folder = Dir.mktmpdir("rbs-parity-script")
    FileUtils.mkdir_p([File.join(@folder, "lib", "parity"), File.join(@folder, "sig")])
    write("lib/parity/greeter.rb", "require \"parity/helper\"\nmodule Parity\n  class Greeter\n    def call = Helper.hello\n  end\nend\n")
    write("lib/parity/helper.rb", "module Parity\n  module Helper\n    def self.hello = 1\n  end\nend\n")
    write("sig/parity.rbs", <<~RBS)
      module Parity
        module Helper
          def self.hello: () -> Integer
        end
        class Greeter
          def call: () -> Integer
        end
      end
    RBS
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  def test_signatures_that_agree_with_the_library_pass
    out, err, status = run_script

    assert_predicate status, :success?, err
    assert_equal "✅ Every signature has an implementation and every public method a signature\n", out
  end

  def test_a_disagreement_is_listed_with_how_to_fix_it_and_fails
    write("sig/parity.rbs", File.read(File.join(@folder, "sig", "parity.rbs")).sub("def call: () -> Integer\n", ""))

    out, err, status = run_script

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_includes err, "❌ Signatures and implementations disagree:\n  Parity::Greeter#call: public in lib/ but has no signature\n"
    assert_includes err, "Fix the signature or the implementation. Allow a key with --allow"
  end

  def test_an_allowed_key_is_left_out_of_the_disagreement
    write("sig/parity.rbs", File.read(File.join(@folder, "sig", "parity.rbs")).sub("def call: () -> Integer\n", ""))

    out, err, status = run_script("--allow", "Parity::Greeter#call")

    assert_predicate status, :success?, err
    assert_includes out, "✅"
  end

  def test_modules_a_native_extension_defines_are_checked_by_their_prefix
    _out, err, status = run_script("--native", "Comparable")

    assert_equal 1, status.exitstatus
    assert_includes err, "  Comparable#clamp: public in lib/ but has no signature\n"
  end

  private def run_script(*options)
    lib = File.join(@folder, "lib")
    TaskScript.run("rbs_parity.rb", "--sig", File.join(@folder, "sig"), "--lib", lib, *options)
  end

  private def write(path, content)
    File.write(File.join(@folder, path), content)
  end
end
