# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "stringio"

# The files the gate's checks read (tasks/lint.rake, the Rakefile's RDoc
# task, and the Steepfile), each a list of paths relative to the
# repository's +root+ that git tracks, and never a file a build left in
# the working copy, such as the gems examples/lota_pop unpacks into its
# vendor/cache: a check judges Fledge's code, and what it passes on a
# clean clone it passes on one where a task has run. The fast check
# (tasks/check.rake) narrows the lints to those a change touches. Also
# how both find a tool on PATH.
module LintFiles
  # The files RDoc's coverage counts (Rakefile, RDoc::Task).
  DOCUMENTED = %r{\A(?:(?:lib|examples)/.*\.rb|README\.rdoc)\z}
  # The first bytes of a file shellcheck checks.
  SHEBANGS = ["#!/usr/bin/env bash", "#!/bin/sh"].freeze

  extend self

  # The shell scripts: the tracked files in bin and .github/scripts that
  # start with a shell's shebang.
  def shell(root)
    tracked(root, "bin", ".github/scripts").select do |path|
      File.read(File.join(root, path), 64).start_with?(*SHEBANGS)
    end
  end

  # The GitHub Actions workflows actionlint checks.
  def workflows(root)
    tracked(root, ".github/workflows").grep(/\.ya?ml\z/)
  end

  # The Usage specs of the command line, which usage lint checks.
  def usage_specs(root)
    tracked(root, "docs/reference").grep(/\.usage\.kdl\z/)
  end

  # The C and its headers of the launcher and the mobile embedding API,
  # which clang-format checks.
  def c(root)
    tracked(root, "runtime/launcher", "runtime/mobile").grep(/\.[ch]\z/)
  end

  # The files RDoc documents and its coverage counts.
  def documented(root)
    tracked(root, "lib", "examples", "README.rdoc").grep(DOCUMENTED)
  end

  # The Ruby files RubyCritic rates.
  def rated(root)
    tracked(root, "exe", "lib", "sig").grep(/\.rb\z/)
  end

  # The files RuboCop inspects that git tracks. RuboCop's own
  # configuration decides which files it inspects (+inspected+), and
  # git which files are in the repository, so the list is the files in
  # both: RuboCop's Exclude and git's tracking each keep their own
  # meaning.
  def ruby(root, inspected: rubocop_inspects)
    inspected & tracked(root, ".")
  end

  # The files RuboCop's configuration selects under the current folder,
  # which a run in the repository's root names relative to it, as
  # rubocop -L lists them.
  def rubocop_inspects
    require "rubocop"
    listed = StringIO.new
    saved, $stdout = $stdout, listed
    begin
      RuboCop::CLI.new.run(["-L"])
    ensure
      $stdout = saved
    end
    listed.string.lines.map(&:chomp)
  end

  # The path of the executable +name+ on the PATH in +env+, or nil. On
  # Windows a name is tried with each extension PATHEXT lists, as cmd
  # does, so shellcheck is found as shellcheck.exe.
  def which(name, env = ENV)
    extensions = ["", *(env.fetch("PATHEXT", "").split(File::PATH_SEPARATOR) if Gem.win_platform?)]
    env.fetch("PATH", "").split(File::PATH_SEPARATOR).product(extensions).map { |dir, extension| File.join(dir, name + extension) }
      .find { |path| File.file?(path) && File.executable?(path) }
  end

  # The files git tracks under +dirs+ that are still there: a file
  # deleted and not yet committed is tracked, and no tool can read it.
  def tracked(root, *dirs)
    IO.popen(["git", "ls-files", "-z", "--", *dirs], chdir: root, &:read).split("\0")
      .select { |path| File.exist?(File.join(root, path)) }
  end
end
