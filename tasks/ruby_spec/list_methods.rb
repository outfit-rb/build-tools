# frozen_string_literal: true

# Prints each method of the Ruby that runs it, for RubySpec::MethodList: a
# line of + and the method's name for one that Ruby implements, and of -
# for one that it defines and doesn't implement. The check runs it on
# the ruby under test, in the app on a phone, so it requires only what
# the ruby holds.
#
# A method that Ruby's C source defines as rb_f_notimplement, as it does
# where configure found no function of the system's to call, raises
# NotImplementedError. respond_to? answers false for it, but needs an
# object of the class, and nothing makes one of every class. inspect
# marks the method itself (proc.c, method_inspect).
require "rbconfig"

# Requires the feature +name+ of an extension. debug's, prism's, and
# rbs's extensions load only after their gems' Ruby code, whose own
# require of them would start a debugger in debug's case. None of the
# three defines a method that it doesn't implement.
def load_extension(name)
  require name
rescue NameError => e
  warn "#{name}: #{e.message}"
end

# The features of the extensions in +folder+. Those of enc/ hold
# encodings, and define no method.
def extensions(folder)
  Dir.glob("**/*.#{RbConfig::CONFIG.fetch('DLEXT')}", base: folder).reject { |file| file.start_with?("enc/") }.sort.map { |file| file.delete_suffix(File.extname(file)) }
end

extensions(RbConfig::CONFIG.fetch("rubyarchdir")).each { |name| load_extension(name) }
Gem::Specification.sort_by(&:name).each do |specification|
  names = extensions(specification.extension_dir)
  gem specification.name unless names.empty?
  names.each { |name| load_extension(name) }
end

# A line for each method that +owner+ defines, after +prefix+, but for
# those in +except+.
def lines(owner, prefix, except: [])
  names = owner.instance_methods(false) + owner.private_instance_methods(false) - except
  names.map { |name| "#{owner.instance_method(name).inspect.include?('(not-implemented)') ? '-' : '+'} #{prefix}#{name}" }
end

# A class may define a name of its own, so Module's is asked. An
# anonymous class has none, or one that holds its address, which differs
# in each process.
name_of = Module.instance_method(:name)
found = ObjectSpace.each_object(Module).flat_map do |mod|
  name = name_of.bind_call(mod)
  next [] if name.nil? || name.start_with?("#<")

  # A module function is a private instance method too, and one line
  # tells of both.
  functions = mod.singleton_class.instance_methods(false)
  functions &= mod.private_instance_methods(false)
  lines(mod, "#{name}#", except: functions) + lines(mod.singleton_class, "#{name}.")
end
puts found.uniq.sort
