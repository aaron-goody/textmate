#!/usr/bin/env tmruby
# Commands that work with an older revision of the active file: pick it from
# the file’s history in a list (TextMate’s Dialog2), then
#
#   hg_revisions.rb diff            diff the file with that revision
#   hg_revisions.rb diff-revisions  diff two revisions of the file
#   hg_revisions.rb revert          revert the file(s) to that revision
#   hg_revisions.rb view            open that revision in TextMate

require 'open3'
require 'shellwords'
require 'tmpdir'
require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"
require "#{ENV['TM_SUPPORT_PATH']}/lib/exit_codes"

module Mercurial
  module Revisions
    module_function

    def hg
      ENV['TM_HG'] || 'hg'
    end

    # Run hg with plain output (no aliases, defaults or translations from the
    # user’s configuration); exits with an alert on errors.
    def hg! (*args)
      out, err, status = Open3.capture3({ 'HGPLAIN' => '1' }, hg, *args)
      unless status.success?
        TextMate::UI.alert(:critical, "hg #{args.first} failed", err.strip, 'OK')
        TextMate.exit_discard
      end
      out
    end

    # The revisions that changed +path+, newest first, as [ revision, label ].
    def history (path)
      template = "{rev}\\t{node|short}\\t{date|shortdate}\\t{author|person}\\t{desc|firstline}\\n"
      hg!('log', '--template', template, '--', path).lines.map do |line|
        rev, node, date, author, desc = line.chomp.split("\t", 5)
        [ rev, "#{rev}:#{node}  #{date}  #{author} — #{desc}" ]
      end
    end

    # Let the user pick a revision of +path+; exits when there is none or the
    # dialog is cancelled. A single revision is picked without asking.
    def choose (path, prompt, history = history(path))
      if history.empty?
        TextMate::UI.alert(:informational, 'No Revisions', "No revisions of “#{File.basename(path)}” found.", 'OK')
        TextMate.exit_discard
      end
      label = TextMate::UI.request_item(:title => 'Choose Revision', :prompt => prompt, :items => history.map(&:last))
      TextMate.exit_discard if label.nil?
      history.find { |rev, item| item == label }.first
    end

    def target
      ENV['TM_SELECTED_FILE'] || ENV['TM_FILEPATH'] or abort 'No file selected.'
    end

    def diff (revisions, title)
      if ENV['TM_HG_EXT_DIFF']
        require "#{__dir__}/hg_extdiff"
      else
        require "#{__dir__}/hg_diff"
      end
      Mercurial.diff_active_file(revisions.map { |rev| "-r#{rev}" }.join(' '), title)
    end

    def run (command)
      case command
      when 'diff'
        path = target
        diff([ choose(path, "Diff “#{File.basename(path)}” with revision:") ], 'Diff With Revision…')
      when 'diff-revisions'
        path = target
        history = history(path)
        first = choose(path, "First revision of “#{File.basename(path)}” to compare:", history)
        second = choose(path, "Compare revision #{first} of “#{File.basename(path)}” with:", history.reject { |rev, _| rev == first })
        diff([ first, second ].sort_by(&:to_i), 'Diff Revisions…')
      when 'revert'
        path = ENV['TM_FILEPATH'] or abort 'No file selected.'
        files = ENV['TM_SELECTED_FILES'] ? Shellwords.shellsplit(ENV['TM_SELECTED_FILES']) : [ path ]
        rev = choose(path, "Revert #{files.size == 1 ? "“#{File.basename(files.first)}”" : "#{files.size} files"} to revision:")
        print hg!('revert', '-r', rev, '--', *files)
        puts "Reverted #{files.map { |file| "“#{File.basename(file)}”" }.join(', ')} to revision #{rev}."
      when 'view'
        path = ENV['TM_FILEPATH'] or abort 'No file selected.'
        rev = choose(path, "View revision of “#{File.basename(path)}”:")
        # A private directory keeps the file name (for the grammar) without a
        # fixed, guessable /tmp path; it is removed once TextMate closes the file.
        dir = Dir.mktmpdir('hg-revision')
        file = File.join(dir, File.basename(path))
        File.binwrite(file, hg!('cat', '-r', rev, '--', path))
        pid = Process.spawn('/bin/sh', '-c', '"$0" --wait --name "$1" "$2"; rm -rf "$3"', ENV['TM_MATE'] || 'mate',
                            "#{File.basename(path)} (r#{rev})", file, dir, in: File::NULL, [ :out, :err ] => File::NULL)
        Process.detach(pid)
      else
        abort "Usage: #{File.basename(__FILE__)} diff|diff-revisions|revert|view"
      end
    end
  end
end

Mercurial::Revisions.run(ARGV.first) if __FILE__ == $0
