# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/task_script"
require_relative "../tasks/ruby_spec"

# The methods a ruby defines, listed by the ruby itself.
class RubySpecMethodListTest < Minitest::Test
  MethodList = RubySpec::MethodList

  # io/console has methods for Windows alone, and Windows has no fork, so
  # the Ruby that runs the tests has some that it doesn't implement,
  # whichever the system is.
  def test_a_ruby_lists_each_method_it_defines_once_by_whether_it_implements_it
    out, err, status = TaskScript.run("ruby_spec/list_methods.rb")

    assert_predicate status, :success?, err
    list = MethodList.parse(out)

    assert_empty %w[IO.open String#gsub Process.clock_gettime Kernel.puts Socket#connect StringIO#read OpenSSL::Digest#initialize BigDecimal#sqrt] - list.implemented
    refute_empty list.unimplemented
    list.unimplemented.each { |name| assert_match(/\A[A-Z][\w:]*[#.]\S+\z/, name) }
    assert_empty list.implemented & list.unimplemented
    assert_equal list.implemented.uniq, list.implemented
  end

  # Kernel.puts is a private method of every object too, and one name is
  # enough for a person to list.
  def test_a_module_function_has_one_name
    list = MethodList.of(RbConfig.ruby)

    assert_includes list.implemented, "Kernel.puts"
    refute_includes list.implemented, "Kernel#puts"
  end

  def test_a_ruby_that_cant_list_its_methods_is_an_error
    error = assert_raises(RubySpec::Error) { MethodList.of(RbConfig.ruby, flags: ["-e", "abort 'no extension'"]) }

    assert_equal "#{RbConfig.ruby} couldn't list its methods:\nno extension\n", error.message
    assert_equal "the ruby listed no method:\nhello\n", assert_raises(RubySpec::Error) { MethodList.parse("hello\n") }.message
  end
end
