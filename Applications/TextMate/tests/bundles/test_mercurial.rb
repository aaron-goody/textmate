require_relative 'helper'
require 'fileutils'
require 'tmpdir'
require 'erb'
require 'cgi/escape'
require 'json'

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
        update) printf 'resolving manifests\\ngetting <file>.txt\\n1 files updated, 0 files merged, 0 files removed, 0 files unresolved\\n' ;;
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

  # What hg prints for hg_log.rb's template: a JSON object per changeset.
  # The message would have been run as Ruby by the old ERB-based log.
  CHANGESETS = [
    { 'rev' => 3, 'node' => '3333333333334444444444', 'branch' => 'stable', 'tags' => [ 'tip' ], 'bookmarks' => [ 'feature' ],
      'author' => 'Bob & Co <bob@example.com>', 'date' => [ 1325584800, -3600 ], 'p1rev' => 1, 'p2rev' => 2,
      'desc' => "Merge <%= `touch PWNED` %> \"things\"\n\nDetails & more", 'file_adds' => [ 'dir/a file.txt' ], 'file_mods' => [ 'file.txt' ], 'file_dels' => [ 'old.txt' ] },
    { 'rev' => 2, 'node' => '2222222222223333333333', 'branch' => 'default', 'tags' => [], 'bookmarks' => [],
      'author' => 'alice', 'date' => [ 1325498400, 0 ], 'p1rev' => 1, 'p2rev' => -1,
      'desc' => 'Second', 'file_adds' => [], 'file_mods' => [ 'file.txt' ], 'file_dels' => [] },
  ]

  def fake_log_hg (output)
    File.write(File.join(@dir, 'log.json'), output)
    fake('hg', <<~SH)
      #!/bin/sh
      printf '%s|' "$@" >> "#{@dir}/hg.log"; echo "HGPLAIN=$HGPLAIN" >> "#{@dir}/hg.log"
      case "$1" in
        root) echo "#{@dir}/repo root" ;;
        *)    cat "#{@dir}/log.json"; [ -f "#{@dir}/log.err" ] && cat "#{@dir}/log.err" >&2 ;;
      esac
      exit 0
    SH
  end

  def test_log
    fake_log_hg(CHANGESETS.map { |c| JSON.generate(c) + "\n" }.join)
    out, err, status = run_command('Log', extra: { 'TM_SELECTED_FILES' => "'#{@work}/file.txt' '#{@work}/a b.txt'" })
    assert status.success?, err
    assert_empty err
    refute File.exist?(File.join(@work, 'PWNED'))
    assert_includes out, '<table class="log">'
    assert_includes out, '<table class="log alternate">'
    assert_includes out, '<tr><th>Changeset:</th><td>3:333333333333</td></tr>'
    assert_includes out, '<tr><th>Branch:</th><td>stable</td></tr>'
    assert_includes out, '<tr><th>User:</th><td>Bob &amp; Co</td></tr>'
    assert_includes out, '<pre>Merge &lt;%= `touch PWNED` %&gt; &quot;things&quot;</pre>'
    refute_includes out, 'Details'
    log = File.read(File.join(@dir, 'hg.log'))
    assert_match(/^log\|-l\|10\|-T\|\{dict\(rev, .*\}\\n\|--\|#{Regexp.escape(@work)}\/file\.txt\|#{Regexp.escape(@work)}\/a b\.txt\|HGPLAIN=1$/, log)
  end

  def test_log_verbose
    fake_log_hg(CHANGESETS.map { |c| JSON.generate(c) + "\n" }.join)
    out, err, status = run_command('Log -v', extra: { 'TZ' => 'UTC', 'TM_HG_LOG_LIMIT' => '0' })
    assert status.success?, err
    refute File.exist?(File.join(@work, 'PWNED'))
    assert_includes out, '<tr><th>Revision:</th><td>3 <small>(3333333333334444444444)</small></td></tr>'
    assert_includes out, '<tr><th>Bookmark(s):</th><td>feature</td></tr>'
    assert_includes out, '<tr><th>Parent(s):</th><td>1, 2</td></tr>'
    assert_equal 1, out.scan('Parent(s)').size # not for 2, whose parent is 1
    assert_includes out, '<tr><th>User:</th><td>Bob &amp; Co &lt;bob@example.com&gt;</td></tr>'
    assert_includes out, '<tr><th>Date:</th><td>2012-01-03 11:00 +0100</td></tr>' # hg’s offset is seconds west of UTC
    assert_includes out, "<pre>Merge &lt;%= `touch PWNED` %&gt; &quot;things&quot;\n\nDetails &amp; more</pre>"
    root = "#{@dir}/repo root"
    assert_includes out, %Q{<li class="added"><a href="txmt://open?url=file%3a%2f%2f#{ERB::Util.url_encode("#{root}/dir/a file.txt")}">dir/a file.txt</a></li>}
    assert_includes out, '<li class="deleted">old.txt</li>'
    assert_match(/<li class="modified"><a href="[^"]*file\.txt">file\.txt<\/a> &nbsp;<small>\(<a href="#" onclick="run_command\(/, out)
    refute_match(%r{/tmp/|open -a}, out)
    assert_match(/^log\|-T\|/, File.read(File.join(@dir, 'hg.log'))) # no limit

    # The “Diff With Previous” link: the changes revision 3 made, into a new document.
    onclick = CGI.unescapeHTML(out[/<a href="#" onclick="([^"]*)">Diff With Previous/, 1])
    cmd = JSON.parse(onclick[/\Arun_command\((".*")\); return false;\z/, 1])
    fake('hg', "#!/bin/sh\necho \"$PWD|$*\" > \"#{@dir}/diff.args\"\necho '+change'\n")
    fake('mate', "#!/bin/sh\necho \"$*\" > \"#{@dir}/mate.args\"\ncat > \"#{@dir}/mate.stdin\"\n")
    FileUtils.mkdir_p(root)
    _, err, status = Open3.capture3(env('TM_MATE' => File.join(@bin, 'mate')), '/bin/bash', '-c', cmd)
    assert status.success?, err
    assert_equal "#{root}|diff -c 3 -- #{root}/file.txt\n", File.read(File.join(@dir, 'diff.args'))
    assert_equal "--no-wait --type source.diff --name file.txt (r3).diff\n", File.read(File.join(@dir, 'mate.args'))
    assert_equal "+change\n", File.read(File.join(@dir, 'mate.stdin'))
  end

  def test_incoming
    fake_log_hg("comparing with /remote/repo\nsearching for changes\nno changes found\n")
    out, err, status = run_command('incoming')
    assert status.success?, err
    assert_includes out, '<p id="hginfo">comparing with /remote/repo<br />searching for changes<br />no changes found</p>'
    assert_match(/^incoming\|-T\|/, File.read(File.join(@dir, 'hg.log')))

    fake_log_hg("comparing with /remote/repo\nsearching for changes\n" + JSON.generate(CHANGESETS.last) + "\n")
    File.write(File.join(@dir, 'log.err'), "abort: <no> default push path\n")
    out, err, status = run_command('outgoing')
    assert status.success?, err
    assert_includes out, '<tr><th>Revision:</th><td>2 <small>(2222222222223333333333)</small></td></tr>'
    assert_includes out, '<li class="modified"><a href="txmt://open?url=file%3a%2f%2f'
    refute_includes out, 'Diff With Previous' # not for changesets that are not here (incoming)
    assert_includes out, '<div class="error"><pre>abort: &lt;no&gt; default push path'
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
    assert_includes out, '<p><strong>1 files updated, 0 files merged, 0 files removed, 0 files unresolved</strong></p>'
    assert_includes out, "<ul>\n<li>resolving manifests</li>\n<li>getting &lt;file&gt;.txt</li>\n</ul>"
    assert_includes File.read(File.join(@dir, 'hg.log')), "update -v\n"

    # Nothing to do: hg prints only the summary (this used to crash).
    fake('hg', "#!/bin/sh\necho '0 files updated, 0 files merged, 0 files removed, 0 files unresolved'\n")
    out, = run_script('hg_update.rb')
    assert_includes out, '<p><strong>0 files updated, 0 files merged, 0 files removed, 0 files unresolved</strong></p>'
    refute_includes out, 'class="error"'

    fake('hg', "#!/bin/sh\necho 'abort: uncommitted changes' >&2\nexit 255\n")
    out, = run_script('hg_update.rb')
    assert_includes out, '<li>abort: uncommitted changes</li>'
    assert_includes out, '<div class="error">hg update failed</div>'
  end

  def test_diff
    fake('hg', "#!/bin/sh\nprintf 'diff -r 1234abcd file.txt\\n--- a\\n+++ b\\n@@ -1 +1 @@ ctx\\n-a\\n+b\\n'\n")
    code = "require 'hg_diff'; Mercurial::diff_active_file('-r 3', 'Diff With Revision')"
    out, err, status = Open3.capture3(env('DIALOG' => File.join(@bin, 'dialog')), RbConfig.ruby, '-I', SUPPORT, '-e', code, chdir: @work)
    assert status.success?, err
    assert_includes out, 'diff with revision 3(1234abcd)'
    assert_includes out, "@@ -1 +1 @@\n-a\n+b"
  end

  def test_diff_file_names_are_not_shell_code
    fake('hg', "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\n' \"$arg\"; done > \"#{@dir}/hg.args\"\nprintf 'diff -r 1234abcd x\\n-a\\n+b\\n'\n")
    path = File.join(@work, 'a "$(touch PWNED)" b.txt')
    { 'hg_diff' => [ "diff", "-r3", "--", path ], 'hg_extdiff' => [ "opendiff", "-r3", "--", path ] }.each do |lib, args|
      code = "require '#{lib}'; Mercurial::diff_active_file('-r3', 'Diff With Revision')"
      _, err, status = Open3.capture3(env('DIALOG' => File.join(@bin, 'dialog'), 'TM_FILEPATH' => path, 'TM_HG_EXT_DIFF' => 'opendiff'), RbConfig.ruby, '-I', SUPPORT, '-e', code, chdir: @work)
      assert [ 0, 206 ].include?(status.exitstatus), err
      assert_equal args, File.read(File.join(@dir, 'hg.args')).split("\n"), lib
    end
    refute File.exist?(File.join(@work, 'PWNED'))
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

  def test_no_dead_links
    text = File.read(File.join(BUNDLE, 'info.plist')) + File.read(File.join(SUPPORT, 'hg_show_help.rb'))
    refute_match(/selenic\.com|changesapp|hgmerge|0\.9\.1/, text)
    assert_includes text, 'https://www.mercurial-scm.org/'
    assert_includes text, 'https://wiki.mercurial-scm.org/'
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
    when '-a'    then STDIN.read; print 'token' # progress window: open,
    when '-t'    then STDIN.read                # update,
    when '-x'    then nil                       # close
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

  def test_simple_commands
    fake('hg', "#!/bin/sh\n{ pwd; for arg in \"$@\"; do printf '%s\\n' \"$arg\"; done; } > \"#{@dir}/hg.args\"\n")
    selected = { 'TM_SELECTED_FILES' => "'#{@work}/a \"$(touch PWNED)\" b.txt' '#{@work}/file.txt'" }
    { 'Add' => 'add', 'Remove' => 'remove', 'Revert' => 'revert' }.each do |name, cmd|
      _, err, status = run_command(name, extra: selected)
      assert status.success?, "#{name}: #{err}"
      assert_equal [ cmd, '--', "#{@work}/a \"$(touch PWNED)\" b.txt", "#{@work}/file.txt" ], File.read(File.join(@dir, 'hg.args')).split("\n").drop(1), name
      _, err, status = run_command(name)
      assert status.success?, "#{name}: #{err}"
      assert_equal [ cmd, '--', "#{@work}/file.txt" ], File.read(File.join(@dir, 'hg.args')).split("\n").drop(1), name
    end
    refute File.exist?(File.join(@work, 'PWNED'))

    project = File.join(@dir, 'project')
    FileUtils.mkdir_p(project)
    _, err, status = run_command('AddRemove', extra: { 'TM_PROJECT_DIRECTORY' => project })
    assert status.success?, err
    assert_equal [ project, 'addremove' ], File.read(File.join(@dir, 'hg.args')).split("\n")
  end

  def test_init
    fake('hg', "#!/bin/sh\n{ pwd; echo \"$*\"; } > \"#{@dir}/hg.args\"\n")
    # Without a project: in the file’s folder (it used to `cd ""`, i.e. to $HOME).
    out, err, status = run_command('Init', extra: { 'TM_PROJECT_DIRECTORY' => nil })
    assert status.success?, err
    assert_equal "#{@work}\ninit\n", File.read(File.join(@dir, 'hg.args'))
    assert_equal "Created a Mercurial repository in “#{@work}”.\n", out

    FileUtils.rm_f(File.join(@dir, 'hg.args'))
    out, _, status = run_command('Init', extra: { 'TM_PROJECT_DIRECTORY' => nil, 'TM_DIRECTORY' => nil })
    assert_equal 206, status.exitstatus
    assert_includes out, 'Open a project or save the file first'
    refute File.exist?(File.join(@dir, 'hg.args'))
  end

  def test_commands_parsing_output_use_plain_hg
    File.write(File.join(@dir, 'annotate.txt'), ANNOTATE)
    fake('hg', <<~SH)
      #!/bin/sh
      echo "$1 HGPLAIN=$HGPLAIN" >> "#{@dir}/hg.log"
      case "$1" in
        status)   printf 'M file.txt\\n' ;;
        annotate) cat "#{@dir}/annotate.txt" ;;
        log)      cat "#{@dir}/log.txt" ;;
        commit)   echo "committed" ;;
      esac
    SH
    out, err, status = run_command('Status', extra: { 'CommitWindow' => nil })
    assert status.success?, err
    assert_includes out, '>file.txt</a>'
    out, err, status = run_command('Annotate', extra: { 'TM_LINE_NUMBER' => '1', 'TM_TAB_SIZE' => '4' })
    assert status.success?, err
    assert_includes out, '&lt;second> &amp; line'
    out, err, status = run_command('Commit', extra: { 'TM_SCM_COMMIT_WINDOW' => File.join(@bin, 'commit_window') })
    assert status.success?, err
    assert_includes out, 'committed'
    assert_equal %w[ annotate commit log status ], hg_calls.map { |call| call.split.first }.uniq.sort
    assert_equal [ 'HGPLAIN=1' ], hg_calls.map { |call| call.split.last }.uniq
  end

  def test_undo_asks_first
    fake('hg', "#!/bin/sh\necho \"$*\" >> \"#{@dir}/hg.log\"\ncase \"$2\" in --dry-run) echo 'repository tip rolled back to revision 2 (undo pull)';; *) echo 'rolled back';; esac\n")
    out, err, status = run_command('Undo', extra: { 'HG_TEST_ALERT_BUTTON' => '1' }) # Cancel
    assert status.success?, err
    assert_empty out
    assert_match(/^alert .*Undo the Last Transaction\? .*rolled back to revision 2 \(undo pull\)/m, dialog_log)
    assert_equal [ 'rollback --dry-run' ], hg_calls

    out, err, status = run_command('Undo')
    assert status.success?, err
    assert_equal "rolled back\n", out
    assert_equal [ 'rollback --dry-run', 'rollback --dry-run', 'rollback' ], hg_calls

    fake('hg', "#!/bin/sh\necho 'no rollback information available'\nexit 1\n")
    out, = run_command('Undo')
    assert_equal "no rollback information available\n", out
  end

  def test_pull_and_push
    fake('hg', "#!/bin/sh\necho \"$*|HGPLAIN=$HGPLAIN\" >> \"#{@dir}/hg.log\"\necho \"${1}ing from /remote\"\necho 'no changes found'\n")
    { 'Pull from default repo' => 'pull', 'Push to default repo' => 'push' }.each do |name, cmd|
      out, err, status = run_command(name)
      assert status.success?, "#{name}: #{err}"
      assert_equal "#{cmd}ing from /remote\nno changes found\n", out, name # used to print nothing
      assert_equal "#{cmd}|HGPLAIN=1", hg_calls.last
    end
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

# The same commands against a real repository, to catch changes in hg's
# output. Skipped when Mercurial is not installed.
class TestMercurialWithHg < TestMercurial
  HG = ENV['TM_HG'] || [ *ENV['PATH'].split(':'), '/opt/homebrew/bin', '/usr/local/bin' ].map { |dir| File.join(dir, 'hg') }.find { |path| File.executable?(path) }

  # Only the tests below, not the inherited ones (they need the fake hg).
  TestMercurial.public_instance_methods(false).grep(/\Atest_/).each { |name| undef_method(name) }

  def setup
    skip 'Mercurial not installed' unless HG
    super
    @dir  = File.realpath(@dir)
    @work = File.join(@dir, 'work dir')
    @bin  = File.join(@dir, 'bin')
    File.delete(File.join(@bin, 'hg'))
    hg!('init')
    hg!('add', 'file.txt')
    hg!('commit', '-m', 'Initial')
    File.write(File.join(@work, 'file.txt'), "first line\n<second> & line\n")
    hg!('commit', '-u', 'Eve <eve@example.com>', '-m', "Evil <%= `touch PWNED` %>\n\nmore")
  end

  def env (extra = {})
    super({ 'TM_HG' => HG, 'HGRCPATH' => File.join(@dir, 'hgrc'), 'HGUSER' => 'Test <test@example.com>', 'TZ' => 'UTC' }.merge(extra))
  end

  def hg! (*args, dir: @work)
    out, status = Open3.capture2e(env, HG, *args, chdir: dir)
    assert status.success?, "hg #{args.join(' ')}: #{out}"
    out
  end

  def test_real_log
    fake('mate', "#!/bin/sh\necho \"$*\" > \"#{@dir}/mate.args\"\ncat > \"#{@dir}/mate.stdin\"\n")
    out, err, status = run_command('Log -v')
    assert status.success?, err
    refute File.exist?(File.join(@work, 'PWNED'))
    assert_includes out, '<tr><th>User:</th><td>Eve &lt;eve@example.com&gt;</td></tr>'
    assert_includes out, "<pre>Evil &lt;%= `touch PWNED` %&gt;\n\nmore</pre>"
    assert_includes out, "txmt://open?url=file%3a%2f%2f#{ERB::Util.url_encode(File.join(@work, 'file.txt'))}"
    assert_match(/<tr><th>Revision:<\/th><td>0 <small>\([0-9a-f]{40}\)<\/small>/, out)

    cmd = JSON.parse(CGI.unescapeHTML(out[/onclick="([^"]*)">Diff With Previous/, 1])[/\Arun_command\((".*")\); return false;\z/, 1])
    _, err, status = Open3.capture3(env('TM_MATE' => File.join(@bin, 'mate')), '/bin/bash', '-c', cmd)
    assert status.success?, err
    assert_includes File.read(File.join(@dir, 'mate.stdin')), "\n+<second> & line\n"
    assert_equal "--no-wait --type source.diff --name file.txt (r1).diff\n", File.read(File.join(@dir, 'mate.args'))
  end

  def test_real_incoming_and_outgoing
    clone = File.join(@dir, 'clone')
    hg!('clone', '-q', @work, clone)
    out, err, status = run_command('incoming', extra: { 'TM_DIRECTORY' => clone, 'WorkPath' => clone })
    assert status.success?, err
    assert_includes out, 'no changes found'
    refute_includes out, 'class="error"'

    File.write(File.join(clone, 'file.txt'), "changed in the clone\n")
    hg!('commit', '-m', 'From <clone>', dir: clone)
    out, err, status = run_command('outgoing', extra: { 'TM_DIRECTORY' => clone, 'WorkPath' => clone })
    assert status.success?, err
    assert_includes out, '<pre>From &lt;clone&gt;</pre>'
    assert_includes out, '<li class="modified">'
  end

  def test_real_status_annotate_update_and_undo
    File.write(File.join(@work, 'file.txt'), "first line\n")
    out, err, status = run_command('Status', extra: { 'CommitWindow' => nil })
    assert status.success?, err
    assert_includes out, '>file.txt</a>'

    hg!('revert', '--all', '--no-backup')
    out, err, status = run_command('Annotate', extra: { 'TM_LINE_NUMBER' => '2', 'TM_TAB_SIZE' => '4' })
    assert status.success?, err
    refute_includes out, 'class="error"'
    assert_includes out, '&lt;second> &amp; line'

    hg!('update', '-q', '0')
    out, = run_script('hg_update.rb')
    assert_includes out, '<p><strong>1 files updated, 0 files merged, 0 files removed, 0 files unresolved</strong></p>'
    assert_includes out, '<li>getting file.txt</li>'

    out, err, status = run_command('Undo', extra: { 'HG_TEST_ALERT_BUTTON' => '1' }) # Cancel
    assert status.success?, err
    assert_empty out
    assert_match(/repository tip rolled back to revision 0 \(undo commit\)/, dialog_log)
    assert_equal "1\n", hg!('log', '-r', 'tip', '-T', '{rev}\n')
  end
end
