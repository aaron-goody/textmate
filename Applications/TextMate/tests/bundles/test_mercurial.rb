require_relative 'helper'
require 'fileutils'
require 'tmpdir'
require 'erb'
require 'cgi/escape'

# Mercurial bundle: the Support scripts turn hg output into HTML. hg itself is
# replaced by a fake script that replays captured output, so these tests run
# without Mercurial installed.
class TestMercurial < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'Mercurial.tmbundle')
  SUPPORT = File.join(BUNDLE, 'Support')

  ANNOTATE = <<~OUT
    alice 1 Mon Jan 02 10:00:00 2012 +0100: first line
    bob 2 Tue Jan 03 11:00:00 2012 +0100: <second> & line
  OUT

  LOG = <<~OUT
    changeset:   2:abcdef012345
    user:        bob
    summary:     Fix “things”

    changeset:   1:0123456789ab
    user:        alice
    summary:     Initial
  OUT

  def setup
    @dir  = Dir.mktmpdir('hg_test')
    @work = File.join(@dir, 'work dir')
    @bin  = File.join(@dir, 'bin')
    FileUtils.mkdir_p([ @work, @bin ])
    File.write(File.join(@work, 'file.txt'), "first line\n")
    fake('hg', <<~SH)
      #!/bin/sh
      echo "$*" >> "#{@dir}/hg.log"
      case "$1" in
        log)    cat "#{@dir}/log.txt" ;;
        status) printf 'M file.txt\\n? new.txt\\n' ;;
        commit) echo "committed: $*" ;;
        update) printf 'resolving manifests\\nfile.txt, other.txt\\n' ;;
      esac
    SH
    fake('tm_query', "#!/bin/sh\ncase \"$2\" in fontName) echo 'Menlo Regular';; fontSize) echo 13;; esac\n")
    fake("dialog", "#!/bin/sh\ncat >/dev/null\necho 1\n")
    fake('commit_window', "#!/bin/sh\necho \"-m 'a message'\"\n")
    File.write(File.join(@dir, 'log.txt'), LOG)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def fake (name, script)
    File.write(File.join(@bin, name), script)
    File.chmod(0755, File.join(@bin, name))
  end

  def env (extra = {})
    {
      'TM_BUNDLE_SUPPORT' => SUPPORT,
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'PATH'              => [ @bin, File.join(BundleSupportTest::SUPPORT, 'bin'), ENV['PATH'] ].join(':'),
      'TM_HG'             => File.join(@bin, 'hg'),
      'TM_QUERY'          => File.join(@bin, 'tm_query'),
      'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
      'HOME'              => @dir,
      'TM_FILEPATH'       => File.join(@work, 'file.txt'),
      'TM_DIRECTORY'      => @work,
      'WorkPath'          => @work,
      'TM_SELECTED_FILES' => nil,
      'TM_PROJECT_DIRECTORY' => nil,
    }.merge(extra)
  end

  def run_script (script, stdin: '', args: [], extra: {})
    out, err, status = Open3.capture3(env(extra), RbConfig.ruby, '-W:deprecated', '--', File.join(SUPPORT, script), *args, stdin_data: stdin, chdir: @work)
    assert status.success?, "#{script} failed:\n#{err}\n#{out}"
    [ out, err ]
  end

  def test_annotate
    out, err = run_script('format_annotate.rb', stdin: ANNOTATE, extra: { 'TM_LINE_NUMBER' => '2', 'TM_TAB_SIZE' => '4' })
    assert_empty err
    refute_match(/class="error"/, out)
    assert_match(%r{<td class="revcol" title="[^"]*Initial">1</td>}, out)
    assert_match(%r{<td class="namecol current_line" title="[^"]*Fix “things”\s*">bob</td>}, out)
    assert_includes out, '&lt;second> &amp; line</a>'
    assert_includes out, 'txmt://open?url=file%3a%2f%2f'
    assert_includes out, '&amp;line=2'
    assert_includes out, 'font: 13px "Menlo Regular"'
  end

  def test_annotate_reports_unexpected_lines
    out, = run_script('format_annotate.rb', stdin: "garbage\n", extra: { 'TM_LINE_NUMBER' => '1', 'TM_TAB_SIZE' => '4' })
    assert_includes out, '<h2>NoMatch</h2>'
    assert_includes out, 'garbage'
  end

  def test_status
    out, err = run_script('format_status.rb', stdin: "M file.txt\n? new file.txt\nA added.txt\n", args: [ '--status' ])
    assert_empty err
    assert_match(%r{<td class="status_col modified" title="File Modified" id="status1">M</td>}, out)
    assert_match(%r{<td class="status_col unknown" title="File Unknown" id="status2">\?</td>}, out)
    assert_match(/hg_add\(&quot;.*new\\\\ file\.txt&quot;,2\)/, out)
    assert_match(/hg_revert\(&quot;.*added\.txt&quot;,3,/, out)
    assert_includes out, "tmruby -- "
    assert_includes out, '>file.txt</a>'
  end

  # Run the shell command a JavaScript function of an HTML page builds
  # (`cmd = '…' + filename + '…'`), as TextMate.system would.
  def run_page_command (html, function, filename, env = {}, displayname: filename)
    js = html[/#{function} = function\(.*?\n(.*?)\n\s*\};/m, 1] or flunk "no #{function}"
    expr = js[/^\s*cmd = (.*)$/, 1] or flunk "no cmd in #{function}"
    vars = { 'filename' => filename, 'displayname' => displayname }
    cmd = expr.scan(/'((?:[^'\\]|\\.)*)'|(filename|displayname)/).map { |str, var| var ? vars[var] : str.gsub(/\\(.)/, '\1') }.join
    Open3.capture3(self.env(env), '/bin/bash', '-c', cmd)
  end

  def test_status_diff_button
    out, = run_script('format_status.rb', stdin: "M file.txt\n", args: [ '--status' ])
    refute_match(%r{/tmp/|open -a|osascript|SystemUIServer}, out)
    fake('hg', "#!/bin/sh\necho \"$*\" > \"#{@dir}/hg.args\"\nprintf 'diff -r 0 file.txt\\n-a\\n+b\\n'\n")
    fake('mate', "#!/bin/sh\necho \"$*\" > \"#{@dir}/mate.args\"\ncat > \"#{@dir}/mate.stdin\"\n")
    _, err, status = run_page_command(CGI.unescapeHTML(out), 'diff_to_mate', "'#{@work}/file.txt'", { 'TM_MATE' => File.join(@bin, 'mate') })
    assert status.success?, err
    assert_equal "diff #{@work}/file.txt\n", File.read(File.join(@dir, 'hg.args'))
    assert_equal "--no-wait --type source.diff --name file.txt.diff\n", File.read(File.join(@dir, 'mate.args'))
    assert_equal "diff -r 0 file.txt\n-a\n+b\n", File.read(File.join(@dir, 'mate.stdin'))
  end

  def test_status_revert_and_remove_buttons
    out, = run_script('format_status.rb', stdin: "M file.txt\n", args: [ '--status' ])
    page = CGI.unescapeHTML(out)
    File.write(File.join(@bin, 'dialog'), "#!#{RbConfig.ruby}\n#{FAKE_DIALOG}")
    File.chmod(0755, File.join(@bin, 'dialog'))
    fake('hg', "#!/bin/sh\necho \"$*\" >> \"#{@dir}/hg.args\"\n")
    env = { 'DIALOG' => File.join(@bin, 'dialog'), 'HG_TEST_DIALOG_LOG' => File.join(@dir, 'dialog.log'), 'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT }
    file = "'#{@work}/a b.txt'"

    [ [ 'hg_revert_confirm', 'revert', 'Revert File?' ], [ 'hg_remove', 'remove', 'Remove File?' ] ].each do |function, hg_command, title|
      FileUtils.rm_f([ File.join(@dir, 'hg.args'), File.join(@dir, 'dialog.log') ])
      out, err, status = run_page_command(page, function, file, env.merge('HG_TEST_ALERT_BUTTON' => '1')) # Cancel
      assert_equal 1, status.exitstatus, "#{function}: #{err}"
      assert_empty out + err
      assert_match(/^alert --alertStyle warning --title #{Regexp.escape(title)} .*a b\.txt/, File.read(File.join(@dir, 'dialog.log')))
      refute File.exist?(File.join(@dir, 'hg.args')), "#{function} ran hg after Cancel"

      out, err, status = run_page_command(page, function, file, env)
      assert status.success?, "#{function}: #{out}#{err}"
      assert_equal "#{hg_command} -- #{@work}/a b.txt\n", File.read(File.join(@dir, 'hg.args'))
    end
    refute_match(/osascript|tell app/, File.read(File.join(SUPPORT, 'revert_file.rb')) + File.read(File.join(SUPPORT, 'remove_file.rb')))
  end

  def test_status_without_changes
    out, = run_script('format_status.rb', args: [ '--status' ])
    assert_includes out, 'File(s) not modified'
  end

  def test_log
    # What `hg log --style map-log.changelog` produces: ERB, run by format_log.rb.
    template = File.read(File.join(SUPPORT, 'map-log.changelog'))[/^changeset = "(.*)"$/, 1].gsub('\\"', '"').gsub('\\n', "\n")
    hg_out = %w[ 2 1 ].map do |rev|
      template.gsub('{rev}', rev).gsub('{node|short}', "abc#{rev}").gsub('{author|person}', 'Bob &amp; Co')
              .gsub('{desc|firstline|fill68|strip}', "Change #{rev}").gsub(/\{(tags|branches)\}/, '')
    end.join
    out, err = run_script('format_log.rb', stdin: hg_out)
    assert_empty err
    assert_includes out, '<table class="log">'
    assert_includes out, '<table class="log alternate">'
    assert_includes out, '<td>2:abc2</td>'
    assert_includes out, 'Change 1'
  end

  def test_log_verbose_file_links
    file = File.read(File.join(SUPPORT, 'map-log.changelog'))[/^file = '(.*)'$/, 1].gsub("\\'", "'").gsub('\\"', '"').gsub('\\n', "\n")
    hg_out = "<% $therev = 3 %>" + file.gsub('{file}', 'dir/a file.txt')
    out, err = run_script('format_log.rb', stdin: hg_out)
    assert_empty err
    assert_includes out, "txmt://open?url=file%3a%2f%2f#{ERB::Util.url_encode(@work + '/dir/a file.txt')}"
    assert_includes out, 'diff_and_open_tm('
    assert_includes out, ", 3, '/tmp/"
  end

  def test_incoming
    out, = run_script('format_log.rb', stdin: "comparing\nsearching for changes\nno changes found\n", args: [ '--in' ])
    assert_includes out, '<p id="hginfo">searching for changes...<br />no changes found</p>'
  end

  def test_commit
    out, err = run_script('hg_commit.rb', extra: { 'CommitWindow' => File.join(@bin, 'commit_window'), 'TM_SELECTED_FILES' => "'#{@work}/file.txt'" })
    assert_empty err
    assert_includes out, 'These files are not added to the repository'
    assert_includes out, '<li>new.txt</li>'
    assert_includes out, "committed: commit -m a message"
  end

  def test_update
    out, = run_script('hg_update.rb')
    assert_includes out, '<p><strong>resolving manifests</strong></p>'
    assert_includes out, '<li> other.txt</li>'
  end

  def test_diff
    fake('hg', "#!/bin/sh\nprintf 'diff -r 1234abcd file.txt\\n--- a\\n+++ b\\n@@ -1 +1 @@ ctx\\n-a\\n+b\\n'\n")
    code = "require 'hg_diff'; Mercurial::diff_active_file('-r 3', 'Diff With Revision')"
    out, err, status = Open3.capture3(env('DIALOG' => File.join(@bin, 'dialog')), RbConfig.ruby, '-I', SUPPORT, '-e', code, chdir: @work)
    assert status.success?, err
    assert_includes out, 'diff with revision 3(1234abcd)'
    assert_includes out, "@@ -1 +1 @@\n-a\n+b"
  end

  def test_formated_date
    out, err, = Open3.capture3(env, RbConfig.ruby, '-w', '-e', <<~'RUBY')
      require ENV['TM_BUNDLE_SUPPORT'] + '/hg_helper.rb'
      include HGHelper
      puts formated_date('Mon Jan 02 10:00:00 2012 +0100', '%Y-%m-%d %H:%M')
      puts make_tm_link('/tmp/a b', 3)
    RUBY
    assert_empty err
    assert_equal "2012-01-02 10:00\ntxmt://open?url=file%3a%2f%2f%2ftmp%2fa%20b&amp;line=3\n", out
  end

  def test_help
    out, = run_script('hg_show_help.rb')
    assert_includes out, 'Hg Bundle Help'
  end

  # ---- commands, run like TextMate does ----------------------------------

  # Dialog2 stand-in: logs its arguments; request_item (nib) answers with the
  # queued items, alerts with the first button.
  FAKE_DIALOG = <<~'RUBY'
    require "#{ENV['TM_SUPPORT_PATH']}/lib/osx/plist"
    File.open(ENV['HG_TEST_DIALOG_LOG'], 'a') { |f| f.puts ARGV.join(' ') }
    case ARGV[0]
    when 'nib'
      if ARGV[1] == '--load'
        print 'token'
      else
        queue = File.readlines(ENV['HG_TEST_DIALOG_QUEUE'], chomp: true)
        File.write(ENV['HG_TEST_DIALOG_QUEUE'], queue.drop(1).map { |line| "#{line}\n" }.join)
        answer = queue.first.to_s
        print({ 'eventInfo' => answer.empty? ? {} : { 'returnArgument' => [ answer ] } }.to_plist)
      end
    when 'alert' then print({ 'buttonClicked' => ENV['HG_TEST_ALERT_BUTTON'].to_i }.to_plist)
    end
  RUBY

  # hg stand-in for the revision commands: three revisions of file.txt.
  FAKE_HG = <<~'SH'
    #!/bin/sh
    printf '%s|' "$@" >> "$HG_TEST_LOG"; echo "HGPLAIN=$HGPLAIN" >> "$HG_TEST_LOG"
    case "$1" in
      log)    printf '2\t2222aaaa\t2012-01-03\tbob\tFix “things”\n1\t1111aaaa\t2012-01-02\talice\tSecond\n0\t0000aaaa\t2012-01-01\talice\tInitial\n' ;;
      cat)    printf 'old <content>\n' ;;
      diff)   printf 'diff -r 1111aaaa -r 2222aaaa file.txt\n--- a/file.txt\n+++ b/file.txt\n@@ -1 +1 @@\n-a\n+b\n' ;;
      revert) ;;
    esac
  SH

  # The command (property list) with the given name.
  def command (name)
    @commands ||= Dir.glob(File.join(BUNDLE, 'Commands', '*')).map { |path| OSX::PropertyList.load(File.binread(path)) }
    # (some names are indented with U+202F)
    @commands.find { |item| item['name'].sub(/\A[[:space:]]+/, '') == name } or flunk "no command #{name}"
  end

  def run_command (name, answers: [], extra: {})
    File.write(File.join(@dir, 'command'), command(name)['command'])
    File.chmod(0755, File.join(@dir, 'command'))
    File.write(File.join(@bin, 'dialog'), "#!#{RbConfig.ruby}\n#{FAKE_DIALOG}")
    File.chmod(0755, File.join(@bin, 'dialog'))
    File.write(File.join(@dir, 'dialog.queue'), answers.map { |answer| "#{answer}\n" }.join)
    env = env({
      'TM_SUPPORT_PATH'      => BundleSupportTest::SUPPORT,
      'DIALOG'               => File.join(@bin, 'dialog'),
      'TM_MATE'              => File.join(@bin, 'mate'),
      'HG_TEST_DIALOG_QUEUE' => File.join(@dir, 'dialog.queue'),
      'HG_TEST_DIALOG_LOG'   => File.join(@dir, 'dialog.log'),
      'HG_TEST_LOG'          => File.join(@dir, 'hg.log'),
      'TM_FILENAME'          => 'file.txt',
      'RUBYOPT'              => '-W:deprecated',
    }.merge(extra))
    out, err, status = Open3.capture3(env, File.join(@dir, 'command'), chdir: @work)
    [ out, err, status ]
  end

  def dialog_log
    File.exist?(File.join(@dir, 'dialog.log')) ? File.read(File.join(@dir, 'dialog.log')) : ''
  end

  def hg_calls
    File.readlines(File.join(@dir, 'hg.log'), chomp: true)
  end

  def item (rev)
    { '2' => '2:2222aaaa  2012-01-03  bob — Fix “things”', '1' => '1:1111aaaa  2012-01-02  alice — Second', '0' => '0:0000aaaa  2012-01-01  alice — Initial' }[rev]
  end

  def test_diff_with_revision
    fake('hg', FAKE_HG)
    out, err, status = run_command('Diff with Revision…', answers: [ item('1') ])
    assert status.success?, err
    assert_empty err
    assert_includes out, "diff with revision 1(1111aaaa)"
    assert_includes out, "-a\n+b\n"
    assert_match(/^nib --load .*RequestItem\.nib/, dialog_log)
    assert_includes dialog_log, 'Fix “things”'
    assert_equal "log|--template|{rev}\\t{node|short}\\t{date|shortdate}\\t{author|person}\\t{desc|firstline}\\n|--|#{@work}/file.txt|HGPLAIN=1", hg_calls.first
    assert_match(/^diff\|-r1\|/, hg_calls.last)
    refute_match(/CocoaDialog|osascript|SystemUIServer/, command('Diff with Revision…')['command'])
  end

  def test_diff_revisions
    fake('hg', FAKE_HG)
    out, err, status = run_command('Diff Revisions…', answers: [ item('2'), item('0') ])
    assert status.success?, err
    assert_includes out, 'diff of revs 0 (1111aaaa) and 2 (2222aaaa)'
    assert_match(/^diff\|-r0\|-r2\|/, hg_calls.last)
    refute_includes dialog_log.lines.last(2).join, '2:2222aaaa' # the second list leaves out the first choice
  end

  def test_revision_commands_cancelled
    fake('hg', FAKE_HG)
    [ 'Diff with Revision…', 'Diff Revisions…', 'Revert to Revision…', 'View Revision…' ].each do |name|
      File.write(File.join(@dir, 'hg.log'), '')
      out, err, status = run_command(name, answers: [ '' ])
      assert_equal 200, status.exitstatus, "#{name}: #{err}" # exit_discard
      assert_empty out, name
      assert_equal 1, hg_calls.size, "#{name} ran hg after cancelling: #{hg_calls}"
    end
  end

  def test_revision_commands_without_history
    fake('hg', "#!/bin/sh\nexit 0\n")
    out, err, status = run_command('View Revision…')
    assert_equal 200, status.exitstatus, err
    assert_empty out
    assert_match(/^alert .*No Revisions/, dialog_log)
  end

  def test_revert_to_revision
    fake('hg', FAKE_HG)
    out, err, status = run_command('Revert to Revision…', answers: [ item('1') ], extra: { 'TM_SELECTED_FILES' => "'#{@work}/file.txt' '#{@work}/a b.txt'" })
    assert status.success?, err
    assert_equal "Reverted “file.txt”, “a b.txt” to revision 1.\n", out
    assert_equal "revert|-r|1|--|#{@work}/file.txt|#{@work}/a b.txt|HGPLAIN=1", hg_calls.last
  end

  def test_view_revision
    fake('hg', FAKE_HG)
    fake('mate', "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\n' \"$arg\"; done > \"#{@dir}/mate.args\"\nfor last; do :; done; cp \"$last\" \"#{@dir}/mate.content\"\n")
    out, err, status = run_command('View Revision…', answers: [ item('0') ])
    assert status.success?, err
    assert_empty out
    args_file = File.join(@dir, 'mate.content') # written last
    50.times { break if File.exist?(args_file); sleep 0.1 }
    args = File.read(File.join(@dir, 'mate.args')).split("\n")
    assert_equal [ '--wait', '--name', 'file.txt (r0)' ], args[0..2]
    assert_equal 'file.txt', File.basename(args[3])
    refute args[3].start_with?('/tmp/rev')
    assert_equal "old <content>\n", File.read(File.join(@dir, 'mate.content'))
    20.times { break unless File.exist?(File.dirname(args[3])); sleep 0.1 }
    refute File.exist?(File.dirname(args[3])), 'temporary directory left behind'
  end
end
