# frozen_string_literal: true

# docs/reference/licensing.md comes from the license audit of every platform's
# runtime, which only CI builds together. runtime/audited.yml records
# what the page reads of those runtimes, so without DIR this writes the
# page in a moment from that record and the repository, which a unit test
# checks before every push. With DIR it audits the runtimes there and
# writes both files, as each run of CI does from the runtimes it built or
# took.
desc "Write docs/reference/licensing.md (and runtime/audited.yml, from every platform's runtime archive in DIR, if given)"
task :licensing, [:dir] do |_task, arguments|
  ruby "tasks/licensing_page.rb", *arguments[:dir]
end
