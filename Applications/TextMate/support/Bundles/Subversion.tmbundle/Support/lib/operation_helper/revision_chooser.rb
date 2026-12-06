require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"
require "#{__dir__}/../subversion"

module Subversion

  # Lets the user pick revisions of a file or folder from its log, in
  # TextMate’s list dialog (Dialog2). The methods return nil when there is no
  # revision to pick (after saying so) or the dialog is cancelled.
  class RevisionChooser

    def initialize(path)
      @path = path
    end

    # The revisions that changed the path, newest first, as [ revision, label ].
    def history
      @history ||= Subversion.log(@path).ordered_entries.map do |entry|
        date = entry.date.respond_to?(:strftime) ? entry.date.getlocal.strftime('%Y-%m-%d') : entry.date
        msg = entry.msg.to_s.strip.lines.first.to_s.chomp
        [ entry.rev.to_s, [ "r#{entry.rev}", date, entry.author, ].compact.join('  ') + (msg.empty? ? '' : " — #{msg}") ]
      end
    end

    # A revision, e.g. "12".
    def revision(prompt = "Choose a revision of “#{name}”:")
      choose(prompt, history)
    end

    # Two revisions, older first, e.g. "7:12".
    def range
      if history.size < 2
        TextMate::UI.alert(:informational, 'Not Enough Revisions', "“#{name}” has only #{history.size == 1 ? 'one revision' : 'no revisions'}, there is nothing to compare.", 'OK')
        return nil
      end
      first = choose("First revision of “#{name}” to compare:", history) or return nil
      second = choose("Compare revision #{first} of “#{name}” with:", history.reject { |rev, _| rev == first }) or return nil
      [ first, second ].sort_by(&:to_i).join(':')
    end

    private

    def name
      File.basename(@path)
    end

    def choose(prompt, items)
      if items.empty?
        TextMate::UI.alert(:informational, 'No Revisions', "No revisions of “#{name}” found.", 'OK')
        return nil
      end
      label = TextMate::UI.request_item(:title => 'Choose Revision', :prompt => prompt, :items => items.map(&:last))
      label && items.find { |_, item| item == label }.first
    end

  end
end
