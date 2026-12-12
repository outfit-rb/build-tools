# frozen_string_literal: true

class LicenseAudit
  # The text of each license and exception a ruby's components are
  # under, by its identifier, as inputs/licenses.yml's texts gives it: a
  # file of the notices, FOLDER/FILE, where ruby/LEGAL is Ruby's LEGAL in
  # the source the ruby is built from (Notices::RUBY), which holds the
  # text of many licenses of the code it lists.
  class Texts
    # The path that stands for Ruby's LEGAL.
    LEGAL = "#{Notices::RUBY}/LEGAL".freeze

    # The texts +map+ (inputs/licenses.yml, parsed) gives, read from the
    # folder +notices+, with +legal+ as Ruby's LEGAL.
    def initialize(map, legal:, notices: Notices::NOTICES)
      @paths = map.fetch("texts", {})
      @legal = legal
      @notices = notices
    end

    # Where the text of the license or exception +id+ is, or nil when the
    # map gives none or its file isn't there.
    def path(id)
      path = @paths[id] or return nil
      (path == LEGAL || File.file?(File.join(@notices, path))) ? path : nil
    end

    # The text of +id+, or nil (#path).
    def text(id)
      path = path(id) or return nil
      (path == LEGAL) ? @legal : File.read(File.join(@notices, path), encoding: "UTF-8")
    end
  end
end
