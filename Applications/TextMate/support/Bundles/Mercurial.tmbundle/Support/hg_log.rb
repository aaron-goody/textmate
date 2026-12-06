#!/usr/bin/env tmruby
# Show changesets as HTML:
#
#   hg_log.rb log [-v] [file …]   the log of the files (default: $TM_FILEPATH)
#   hg_log.rb incoming|outgoing   changesets to pull from/push to the default path
#
# hg prints every changeset as a line of JSON (see TEMPLATE), so commit
# messages, user names and file names are only ever data: they are escaped
# here, never evaluated (the old --style map files produced ERB from them).

require 'cgi/escape'
require 'erb'
require 'json'
require 'open3'
require 'shellwords'
require "#{ENV['TM_SUPPORT_PATH']}/lib/textmate"
require "#{ENV['TM_BUNDLE_SUPPORT']}/hg_helper"
require "#{ENV['TM_BUNDLE_SUPPORT']}/getfontpref"

module Mercurial
  class LogView
    include HGHelper

    TEMPLATE = '{dict(rev, node, branch, tags, bookmarks, author, date, desc, file_adds, file_mods, file_dels, p1rev, p2rev)|json}\n'

    def initialize (command, args)
      @command = command
      @verbose = command != 'log' || args.delete('-v')
      @files   = args
      @hg      = ENV['TM_HG'] || 'hg'
      @dir     = ENV['WorkPath'] || ENV['TM_DIRECTORY'] || Dir.pwd
    end

    # Run hg with plain output and UTF-8 text; returns [stdout, stderr].
    def hg (*args)
      out, err, = Open3.capture3({ 'HGPLAIN' => '1', 'HGENCODING' => 'utf-8' }, @hg, *args, chdir: @dir)
      [ out.force_encoding('UTF-8').scrub, err.force_encoding('UTF-8').scrub ]
    end

    def root
      @root ||= hg('root').first.chomp.then { |dir| dir.empty? ? @dir : dir }
    end

    def title
      { 'log' => 'Hg Log', 'incoming' => 'Hg Incoming', 'outgoing' => 'Hg Outgoing' }[@command]
    end

    def run
      case @command
      when 'log'
        limit = (ENV['TM_HG_LOG_LIMIT'] || 10).to_i
        files = @files.empty? ? [ ENV['TM_FILEPATH'] ].compact : @files
        subtitle = files.size == 1 ? files.first : 'Selected Files'
        out, err = hg('log', *(limit > 0 ? [ '-l', limit.to_s ] : []), '-T', TEMPLATE, '--', *files)
      else
        subtitle = @dir
        out, err = hg(@command, '-T', TEMPLATE)
      end
      render(subtitle, out, err)
    end

    def render (subtitle, out, err)
      font = %Q{\n<style type="text/css">\npre { font: 11px #{getfontname}; }\n</style>}
      make_head(title, subtitle, [ "#{ENV['TM_BUNDLE_SUPPORT']}/Stylesheets/hg_style.css", "#{ENV['TM_BUNDLE_SUPPORT']}/Stylesheets/hg_log_style.css" ],
                font + "<script type=\"text/javascript\">\n#{File.read("#{ENV['TM_BUNDLE_SUPPORT']}/log_helper.js")}</script>")
      changesets, info = out.lines.partition { |line| line.start_with?('{') }
      info = info.map(&:strip).reject(&:empty?)
      puts %Q{<p id="hginfo">#{info.map { |line| h(line) }.join('<br />')}</p>} unless info.empty?
      changesets.each_with_index { |line, i| puts changeset(JSON.parse(line), i) }
      puts %Q{<div class="error"><pre>#{h(err)}</pre></div>} unless err.strip.empty?
      make_foot
    end

    def h (text)
      CGI.escapeHTML(text.to_s)
    end

    # hg dates are [ unix time, offset in seconds west of UTC ].
    def date (value)
      time, offset = value
      Time.at(time).getlocal(-offset).strftime('%Y-%m-%d %H:%M %z')
    end

    def person (author)
      author[/\A(.*?)\s*<.*>\z/, 1] || author
    end

    def row (label, html)
      "<tr><th>#{label}:</th><td>#{html}</td></tr>\n"
    end

    def changeset (c, i)
      res = +%Q{<table class="log#{' alternate' if i.odd?}">\n}
      short = c['node'][0, 12]
      if @verbose
        res << row('Revision', "#{c['rev']} <small>(#{h(c['node'])})</small>")
      else
        res << row('Changeset', "#{c['rev']}:#{short}")
      end
      res << row('Branch', h(c['branch'])) unless c['branch'] == 'default'
      res << row('Tag(s)', h(c['tags'].join(', '))) unless c['tags'].empty?
      res << row('Bookmark(s)', h(c['bookmarks'].join(', '))) unless c['bookmarks'].empty?
      if @verbose
        parents = [ c['p1rev'], c['p2rev'] ].reject { |rev| rev == -1 }
        res << row('Parent(s)', parents.join(', ')) unless parents == [ c['rev'] - 1 ] || parents.empty?
        res << row('User', h(c['author']))
        res << row('Date', h(date(c['date'])))
        res << row('Files', files(c, "r#{short}"))
        res << row('Description', "<pre>#{h(c['desc'])}</pre>")
      else
        res << row('User', h(person(c['author'])))
        res << row('Description', "<pre>#{h(c['desc'].lines.first.to_s.strip)}</pre>")
      end
      res << "</table>\n"
    end

    def files (c, id)
      items = c['file_adds'].map { |file| [ 'added', file ] } + c['file_mods'].map { |file| [ 'modified', file ] } + c['file_dels'].map { |file| [ 'deleted', file ] }
      list = items.sort_by(&:last).map do |state, file|
        path = File.join(root, file)
        name = state == 'deleted' ? h(file) : %Q{<a href="txmt://open?url=file%3a%2f%2f#{ERB::Util.url_encode(path)}">#{h(file)}</a>}
        name << diff_link(path, c['rev']) if state == 'modified' && @command == 'log'
        %Q{<li class="#{state}">#{name}</li>}
      end
      %Q{<a id="#{id}_show" href="javascript:show_files('#{id}');">show (#{items.size})</a>\n} +
      %Q{<a id="#{id}_hide" href="javascript:hide_files('#{id}');" class="hidden">hide</a>\n} +
      %Q{<ul id="#{id}" class="hidden">\n#{list.join("\n")}\n</ul>}
    end

    # The changes a revision made to a file: in a new Diff document, or in
    # the external tool set up as $TM_HG_EXT_DIFF (an extdiff command).
    def diff_link (path, rev)
      cd = "cd #{Shellwords.escape(root)} && "
      cmd = if tool = ENV['TM_HG_EXT_DIFF']
        cd + [ @hg, tool, '-c', rev.to_s, '--', path ].shelljoin
      else
        name = "#{File.basename(path)} (r#{rev}).diff"
        cd + [ @hg, 'diff', '-c', rev.to_s, '--', path ].shelljoin + ' 2>&1 | "$TM_MATE" --no-wait --type source.diff --name ' + Shellwords.escape(name)
      end
      %Q{ &nbsp;<small>(<a href="#" onclick="#{h("run_command(#{JSON.generate(cmd)}); return false;")}">Diff With Previous</a>)</small>}
    end
  end
end

if __FILE__ == $0
  command = ARGV.shift
  abort "Usage: #{File.basename(__FILE__)} log [-v] [file …] | incoming | outgoing" unless %w[ log incoming outgoing ].include?(command)
  Mercurial::LogView.new(command, ARGV).run
end
