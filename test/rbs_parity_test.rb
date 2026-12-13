# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/rbs_parity"

# What the gate's signature parity check (rake rbs:parity) reports: each
# way a signature in sig/ and the code in lib/ can disagree about a
# method. Each test loads a small library under a name of its own, which
# the test removes again, and reads its signatures from a folder of its
# own.
class RbsParityTest < Minitest::Test
  # The names the tests give their libraries, so that no two share one.
  COUNTER = Enumerator.produce(1, &:succ)

  def setup
    @name = "ParityFixture#{COUNTER.next}"
    @folder = Dir.mktmpdir("rbs-parity")
  end

  def teardown
    Object.__send__(:remove_const, @name) if Object.const_defined?(@name)
    FileUtils.rm_rf(@folder)
  end

  def test_a_signature_and_an_implementation_that_agree_have_no_violation
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        class Greeter
          attr_reader :greeting
          def initialize(greeting) = @greeting = greeting
          def call = greeting
          def self.build = new("hello")
          private def secret = 1
        end
      end
    RUBY
      module NAME
        class Greeter
          attr_reader greeting: String
          def initialize: (String) -> void
          def call: () -> String
          def self.build: () -> Greeter
          private def secret: () -> Integer
        end
      end
    RBS
  end

  def test_a_module_the_signatures_declare_and_the_library_does_not_define_is_reported
    assert_equal ["NAME::Missing: declared in sig/ but not defined in lib/"], violations(<<~RUBY, <<~RBS)
      module NAME
      end
    RUBY
      module NAME
        class Missing
        end
      end
    RBS
  end

  def test_a_constant_that_is_no_module_is_no_implementation
    assert_equal ["NAME::LIMIT: declared in sig/ but not defined in lib/"].sort, violations(<<~RUBY, <<~RBS).grep(/LIMIT/)
      module NAME
        LIMIT = 3
      end
    RUBY
      module NAME
        module LIMIT
        end
      end
    RBS
  end

  def test_a_method_declared_and_not_defined_is_reported_for_instances_and_singletons
    assert_equal(
      ["NAME::Greeter#call: declared in sig/ but not defined in lib/", "NAME::Greeter.build: declared in sig/ but not defined in lib/"],
      violations(<<~RUBY, <<~RBS),
        module NAME
          class Greeter
          end
        end
      RUBY
        module NAME
          class Greeter
            def call: () -> String
            def self.build: () -> Greeter
          end
        end
      RBS
    )
  end

  def test_a_public_method_without_a_signature_is_reported_and_a_private_one_is_not
    assert_equal(
      ["NAME::Greeter#call: public in lib/ but has no signature", "NAME::Greeter.build: public in lib/ but has no signature"],
      violations(<<~RUBY, <<~RBS),
        module NAME
          class Greeter
            def call = 1
            def self.build = new
            private def helper = 2
          end
        end
      RUBY
        module NAME
          class Greeter
          end
        end
      RBS
    )
  end

  def test_a_method_whose_visibility_differs_is_reported_and_a_protected_one_may_be_declared_public
    assert_equal(
      ["NAME::Greeter#hidden: private in sig/ but public in lib/", "NAME::Greeter#shown: public in sig/ but private in lib/"],
      violations(<<~RUBY, <<~RBS),
        module NAME
          class Greeter
            def hidden = 1
            def shown = 2
            private :shown
            def shared = 3
            protected :shared
          end
        end
      RUBY
        module NAME
          class Greeter
            private def hidden: () -> Integer
            def shown: () -> Integer
            def shared: () -> Integer
          end
        end
      RBS
    )
  end

  def test_the_methods_after_a_private_line_are_private_until_a_public_line
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        class Greeter
          def call = helper
          def other = 1
          private
          def helper = 2
        end
      end
    RUBY
      module NAME
        class Greeter
          def call: () -> Integer
          private
          def helper: () -> Integer
          public
          def other: () -> Integer
        end
      end
    RBS
  end

  def test_a_method_only_an_ancestor_defines_is_reported_with_the_ancestor_named
    assert_equal(
      ["NAME::Child#call: declared in sig/ but only inherited from NAME::Parent; define it here or drop the declaration"],
      violations(<<~RUBY, <<~RBS),
        module NAME
          class Parent
            def call = 1
          end
          class Child < Parent
          end
        end
      RUBY
        module NAME
          class Parent
            def call: () -> Integer
          end
          class Child < Parent
            def call: () -> Integer
          end
        end
      RBS
    )
  end

  def test_a_class_method_only_an_ancestors_class_defines_is_reported_with_that_class_named
    assert_equal(
      ["NAME::Child.make: declared in sig/ but only inherited from #<Class:NAME::Parent>; define it here or drop the declaration"],
      violations(<<~RUBY, <<~RBS),
        module NAME
          class Parent
            def self.make = new
          end
          class Child < Parent
          end
        end
      RUBY
        module NAME
          class Parent
            def self.make: () -> Parent
          end
          class Child < Parent
            def self.make: () -> Child
          end
        end
      RBS
    )
  end

  def test_the_methods_a_struct_or_data_class_generates_count_as_the_classs_own
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        Point = Data.define(:x, :y) do
          def sum = x + y
        end
        class Pair < Struct.new(:left, :right)
        end
      end
    RUBY
      module NAME
        class Point
          attr_reader x: Integer
          attr_reader y: Integer
          def self.new: (Integer, Integer) -> Point
          def sum: () -> Integer
        end
        class Pair
          attr_accessor left: Integer
          attr_accessor right: Integer
          def self.new: (Integer, Integer) -> Pair
        end
      end
    RBS
  end

  def test_data_initialize_is_no_implementation_of_a_signatures_initialize
    assert_includes(
      violations(<<~RUBY, <<~RBS),
        module NAME
          Point = Data.define(:x)
        end
      RUBY
        module NAME
          class Point
            attr_reader x: Integer
            def initialize: (x: Integer) -> void
          end
        end
      RBS
      "NAME::Point#initialize: declared in sig/ but Data#initialize implements it; declare self.new instead",
    )
  end

  def test_self_new_needs_a_new_or_an_initialize_the_library_defines
    assert_equal(
      ["NAME::Bare.new: declared in sig/ but neither new nor initialize is defined in lib/"],
      violations(<<~RUBY, <<~RBS),
        module NAME
          class Bare
          end
          class WithInitialize
            def initialize(value) = @value = value
          end
          class WithNew
            def self.new(value) = allocate
          end
        end
      RUBY
        module NAME
          class Bare
            def self.new: () -> Bare
          end
          class WithInitialize
            def self.new: (Integer) -> WithInitialize
          end
          class WithNew
            def self.new: (Integer) -> WithNew
          end
        end
      RBS
    )
  end

  def test_a_module_functions_self_new_is_an_ordinary_module_method
    assert_equal(
      ["NAME::Factory.new: declared in sig/ but not defined in lib/"],
      violations(<<~RUBY, <<~RBS),
        module NAME
          module Factory
          end
        end
      RUBY
        module NAME
          module Factory
            def self.new: () -> void
          end
        end
      RBS
    )
  end

  def test_the_class_methods_a_data_class_gets_from_define_need_no_signature
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        Point = Data.define(:x)
      end
    RUBY
      module NAME
        class Point
          attr_reader x: Integer
          def self.new: (Integer) -> Point
        end
      end
    RBS
  end

  def test_a_module_function_is_declared_for_the_module_and_for_its_includers
    assert_equal(
      ["NAME::Tools#helper: private in sig/ but public in lib/"].sort,
      violations(<<~RUBY, <<~RBS),
        module NAME
          module Tools
            def helper = 1
            module_function :helper
            public :helper
          end
        end
      RUBY
        module NAME
          module Tools
            def self?.helper: () -> Integer
          end
        end
      RBS
    )
  end

  def test_an_alias_and_an_attribute_writer_are_declared_methods
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        class Box
          attr_writer :lid
          def open = 1
          alias_method :unlock, :open
          class << self
            def make = new
            alias_method :build, :make
          end
        end
      end
    RUBY
      module NAME
        class Box
          attr_writer lid: String
          def open: () -> Integer
          alias unlock open
          def self.make: () -> Box
          alias self.build self.make
        end
      end
    RBS
  end

  def test_an_included_interface_declares_its_methods_on_the_class
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        class Counter
          def count = 1
        end
      end
    RUBY
      module NAME
        interface _Countable
          def count: () -> Integer
          alias total count
        end
        class Counter
          include _Countable
        end
      end
    RBS
  end

  def test_an_included_module_declares_nothing_and_an_unknown_interface_is_skipped
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        module Shared
        end
        class Counter
          include Shared
        end
      end
    RUBY
      module NAME
        module Shared
        end
        class Counter
          include Shared
        end
      end
    RBS
  end

  def test_a_key_that_is_allowed_is_left_out
    lib = <<~RUBY
      module NAME
        class Greeter
          def call = 1
        end
      end
    RUBY
    sig = "module NAME\n  class Greeter\n  end\nend\n"

    assert_empty violations(lib, sig, allowed: ["#{@name}::Greeter#call"])
  end

  def test_only_modules_the_library_folders_define_are_checked_and_native_ones_by_their_prefix
    plain = violations("module NAME\nend\n", "module NAME\nend\n")
    native = violations("module NAME\nend\n", "module NAME\nend\n", native_namespaces: ["Comparable"])

    assert_empty plain
    assert_includes native, "Comparable#clamp: public in lib/ but has no signature"
  end

  def test_a_module_whose_name_is_no_constant_path_is_not_the_librarys
    odd = Module.new.tap { |mod| mod.set_temporary_name("fake<odd>") }

    assert_empty violations("module NAME\nend\n", "module NAME\nend\n")
    assert_equal "fake<odd>", odd.name
  end

  def test_a_singleton_attribute_is_a_declared_method_of_the_class
    assert_empty violations(<<~RUBY, <<~RBS)
      module NAME
        class Config
          class << self
            attr_accessor :level
          end
        end
      end
    RUBY
      module NAME
        class Config
          attr_accessor self.level: Integer
        end
      end
    RBS
  end

  # The violations for the library +lib+ (Ruby, with NAME standing for the
  # name this test's library has) and the signatures +sig+ (RBS, the same).
  private def violations(lib, sig, **)
    FileUtils.mkdir_p([File.join(@folder, "lib"), File.join(@folder, "sig")])
    file = File.join(@folder, "lib", "fixture.rb")
    File.write(file, lib.gsub("NAME", @name))
    File.write(File.join(@folder, "sig", "fixture.rbs"), sig.gsub("NAME", @name))
    load file
    RbsParity.new(sig_dirs: [File.join(@folder, "sig")], lib_dirs: [File.join(@folder, "lib")], **).violations
      .map { |line| line.gsub(@name, "NAME") }
  end
end
