require_relative 'helper'
require 'fileutils'
require 'tmpdir'

# Subversion bundle: models parse `svn … --xml` / plain output, views and
# Support/bin scripts turn them into HTML. svn is replaced by a fake script
# replaying captured output, so these tests run without Subversion installed.
class TestSubversion < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'Subversion.tmbundle')
  SUPPORT = File.join(BUNDLE, 'Support')

  ENV['TM_BUNDLE_SUPPORT'] = SUPPORT
  require File.join(SUPPORT, 'lib', 'subversion')

  STATUS_XML = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <status>
    <target path="/repo/wc">
    <entry path="/repo/wc/modified.txt">
    <wc-status props="none" item="modified" revision="3">
    <commit revision="2"><author>alice</author><date>2012-01-02T10:00:00.000000Z</date></commit>
    </wc-status>
    </entry>
    <entry path="/repo/wc/new file.txt">
    <wc-status props="none" item="unversioned"></wc-status>
    </entry>
    <entry path="/repo/wc/locked.txt">
    <wc-status props="modified" item="added" copied="true" wc-locked="true">
    <lock><token>opaquelocktoken:1</token><owner>bob</owner><created>2012-01-03T10:00:00.000000Z</created></lock>
    </wc-status>
    </entry>
    </target>
    </status>
  XML

  LOG_XML = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <log>
    <logentry revision="2">
    <author>bob</author>
    <date>2012-01-03T11:00:00.000000Z</date>
    <paths>
    <path action="M" kind="file">/trunk/file.txt</path>
    <path action="D" kind="file">/trunk/old &amp; gone.txt</path>
    </paths>
    <msg>Fix &lt;things&gt;
    second line</msg>
    </logentry>
    <logentry revision="1">
    <author>alice</author>
    <date>2012-01-02T10:00:00.000000Z</date>
    <paths>
    <path action="A" kind="file">/trunk/file.txt</path>
    </paths>
    <msg>Initial “import”</msg>
    </logentry>
    </log>
  XML

  INFO_XML = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <info>
    <entry kind="file" path="file.txt" revision="2">
    <url>https://svn.example.com/repo/trunk/file.txt</url>
    <repository><root>https://svn.example.com/repo</root><uuid>8f1d2c3e-0000-0000-0000-000000000000</uuid></repository>
    <wc-info><schedule>normal</schedule><text-updated>2012-01-03T11:00:00.000000Z</text-updated><checksum>abc</checksum></wc-info>
    <commit revision="2"><author>bob</author><date>2012-01-03T11:00:00.000000Z</date></commit>
    </entry>
    </info>
  XML

  BLAME_XML = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <blame>
    <target path="file.txt">
    <entry line-number="1"><commit revision="1"><author>alice</author><date>2012-01-02T10:00:00.000000Z</date></commit></entry>
    <entry line-number="2"><commit revision="2"><author>bob</author><date>2012-01-03T11:00:00.000000Z</date></commit></entry>
    </target>
    </blame>
  XML

  UPDATE_TEXT = <<~OUT
    Updating '.':
    U    file.txt
    A    dir/new.txt
     U   props.txt
    Updated to revision 5.
  OUT

  CHECKOUT_TEXT = <<~OUT
    A    wc/file.txt
    A    wc/dir
    Checked out revision 7.
  OUT

  def setup
    @dir  = File.realpath(Dir.mktmpdir('svn_test'))
    @work = File.join(@dir, 'wc')
    @bin  = File.join(@dir, 'bin')
    FileUtils.mkdir_p([ @work, @bin ])
    File.write(File.join(@work, 'file.txt'), "line one\n<line> two\n")
    { 'status' => STATUS_XML, 'log' => LOG_XML, 'info' => INFO_XML, 'blame' => BLAME_XML, 'update' => UPDATE_TEXT,
      'cat' => File.read(File.join(@work, 'file.txt')) }.each { |cmd, out| File.write(File.join(@dir, "#{cmd}.out"), out) }
    fake('svn', <<~SH)
      #!/bin/sh
      for arg in "$@"; do printf '%s\\n' "$arg"; done >> "#{@dir}/svn.args"
      cat "#{@dir}/$1.out" 2>/dev/null; exit 0
    SH
    # Dialog2: `-a nib` opens a window and prints its token; ignore the rest.
    fake('dialog', "#!/bin/sh\ncat >/dev/null\ncase \"$1\" in -a) echo 1;; esac\n")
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
      'TM_BUNDLE_SUPPORT'    => SUPPORT,
      'TM_BUNDLED_RUBY'      => RbConfig.ruby,
      'PATH'                 => [ File.join(SUPPORT, 'bin'), @bin, File.join(BundleSupportTest::SUPPORT, 'bin'), ENV['PATH'] ].join(':'),
      'TM_SVN'               => File.join(@bin, 'svn'),
      'DIALOG'               => File.join(@bin, 'dialog'),
      'TM_THEME_PATH'        => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
      'HOME'                 => @dir,
      'TM_FILEPATH'          => File.join(@work, 'file.txt'),
      'TM_DIRECTORY'         => @work,
      'TM_PROJECT_DIRECTORY' => @work,
      'TM_SELECTED_FILES'    => nil,
    }.merge(extra)
  end

  # Run a Support script the way the commands do; returns [stdout, stderr, status].
  # Runs with deprecation warnings on (chilled strings etc.); stderr omits
  # warnings from Bundle Support, which is covered by its own tests.
  def run_script (script, *args, stdin: '', extra: {})
    out, err, status = Open3.capture3(env(extra), RbConfig.ruby, '-W:deprecated', '--', File.join(SUPPORT, script), *args, stdin_data: stdin, chdir: @work)
    [ out, without_bundle_support_warnings(err), status ]
  end

  def without_bundle_support_warnings (err)
    err.lines.reject { |line| line.start_with?(BundleSupportTest::SUPPORT) && line.include?(': warning: ') }.join
  end

  def svn_args
    File.read(File.join(@dir, 'svn.args')).split("\n")
  end

  # ---- models ------------------------------------------------------------

  def test_status_codes
    assert_equal 'modified', Subversion::StatusCodes.status('M')
    assert_equal 'unversioned', Subversion::StatusCodes.status('?')
    assert_equal '?', Subversion::StatusCodes.code('unversioned')
  end

  def test_status_listing
    status = Subversion::StatusListing::XmlParser.new(STATUS_XML).status
    assert_equal 3, status.entries.size
    assert_equal [ 'modified.txt', 'new file.txt', 'locked.txt' ], status.paths('/repo/wc/')
    assert_equal 'M:?:AM+LK', status.commit_window_code_string
    assert_equal 'alice', status.entries.first['wc-status']['commit']['author']
    assert_equal Time.utc(2012, 1, 3, 10), status.entries.last['wc-status']['lock']['created']
  end

  def test_log
    log = Subversion::Log::XmlParser.new(LOG_XML).log
    assert_equal [ 1, 2 ], log.revisions
    entry = log.ordered_entries.first
    assert_equal 2, entry.rev
    assert_equal 'bob', entry.author
    assert_equal "Fix <things>\nsecond line", entry.msg
    assert_equal({ '/trunk/file.txt' => 'M', '/trunk/old & gone.txt' => 'D' }, entry.paths)
    assert_equal 'Initial “import”', log.entries[1].msg
  end

  def test_info
    entry = Subversion::Info::XmlParser.new(INFO_XML).info.entries.first
    assert_equal 'file.txt', entry.path
    assert_equal 'https://svn.example.com/repo', entry.repository.root
    assert_equal 'bob', entry.commit.author
    assert_equal Time.utc(2012, 1, 3, 11), entry.wc_info.text_updated
  end

  # As svn 1.15 writes it: attributes on their own lines, empty messages.
  def test_log_with_empty_message
    log = Subversion::Log::XmlParser.new(<<~XML).log
      <?xml version="1.0" encoding="UTF-8"?>
      <log>
      <logentry
         revision="3">
      <author>bob</author>
      <date>2012-01-03T11:00:00.000000Z</date>
      <paths>
      <path
         text-mods="true"
         kind="file"
         action="M"
         prop-mods="false">/trunk/file.txt</path>
      </paths>
      <msg></msg>
      </logentry>
      <logentry
         revision="2">
      <date>2012-01-02T11:00:00.000000Z</date>
      <msg>Say "hi" &amp; &lt;bye&gt;</msg>
      </logentry>
      </log>
    XML
    assert_equal '', log.entries[3].msg
    assert_equal({ '/trunk/file.txt' => 'M' }, log.entries[3].paths)
    assert_nil log.entries[2].author
    assert_equal 'Say "hi" & <bye>', log.entries[2].msg
  end

  def test_blame_view_escapes_messages
    log = Subversion::Log::XmlParser.new(LOG_XML.sub('Initial “import”', 'Say "hi" &amp; &lt;bye&gt;')).log
    blame = Subversion::Blame::XmlParser.new(<<~XML, { 'file.txt' => "one\ntwo\n" }, { 'file.txt' => log }).blame
      <?xml version="1.0" encoding="UTF-8"?>
      <blame>
      <target path="file.txt">
      <entry line-number="1"><commit revision="1"><author>alice</author><date>2012-01-02T10:00:00.000000Z</date></commit></entry>
      <entry line-number="2"></entry>
      </target>
      </blame>
    XML
    assert_equal [ nil, nil ], [ blame.paths.first.lines[2].revision, blame.paths.first.lines[2].author ]
    out, err, status = Open3.capture3(env, RbConfig.ruby, '-e', <<~'RUBY', stdin_data: Marshal.dump(blame))
      require ENV['TM_BUNDLE_SUPPORT'] + '/lib/subversion'
      require ENV['TM_BUNDLE_SUPPORT'] + '/lib/view/blame_html'
      Subversion::Blame::HTMLView.new(Marshal.load(STDIN.read), 1).render
    RUBY
    assert status.success?, err
    assert_includes out, '<tr title="Say &quot;hi&quot; &amp; &lt;bye&gt;">'
    assert_includes out, '<tr title="">'
  end

  def test_blame
    logs = { 'file.txt' => Subversion::Log::XmlParser.new(LOG_XML).log }
    blame = Subversion::Blame::XmlParser.new(BLAME_XML, { 'file.txt' => "line one\nline two\n" }, logs).blame
    path = blame.paths.first
    assert_equal 'file.txt', path.path
    assert_equal [ 1, 2 ], path.lines.keys.sort
    assert_equal 'line two', path.lines[2].content
    assert_equal 'bob', path.lines[2].author
  end

  def test_update_result
    result = Subversion::UpdateResult::PlainTextParser.new(@work, UPDATE_TEXT).update_result
    assert result.updates?
    assert_equal '5', result.revision
    assert_equal [ 'file.txt', 'dir/new.txt', 'props.txt' ], result.items.map(&:relative_path)
    assert_equal [ 'updated', 'added', nil ], result.items.map(&:item_status)
    assert_equal 'updated', result.items.last.property_status
  end

  # svn 1.15, local edit of a file deleted in the repository.
  TREE_CONFLICT_UPDATE_TEXT = <<~OUT
    Updating '.':
       C dir/x.txt
    At revision 4.
    Searching tree conflict details for 'dir/x.txt' in repository:
    Checking r4...Checking r1... done
    Summary of conflicts:
      Tree conflicts: 1
  OUT

  def test_update_result_with_tree_conflict
    result = Subversion::UpdateResult::PlainTextParser.new(@work, TREE_CONFLICT_UPDATE_TEXT).update_result
    refute result.updates?
    assert_equal '4', result.revision
    assert_equal [ 'dir/x.txt' ], result.items.map(&:relative_path)
    assert_equal 'conflicted', result.items.first.tree_conflict_status
  end

  def test_update_view_with_tree_conflict
    File.write(File.join(@dir, 'update.out'), TREE_CONFLICT_UPDATE_TEXT)
    out, err, status = run_script('bin/update.rb', @work)
    assert_equal 205, status.exitstatus, err # not “Already at r4, you are up to date”
    assert_includes out, '<td class="status_col conflicted">C</td>'
    assert_includes out, '>dir/x.txt</a>'
  end

  def test_checkout_result
    result = Subversion::CheckoutResult::PlainTextParser.new(@work, CHECKOUT_TEXT).checkout_result
    assert_equal '7', result.revision
    assert_equal [ 'wc/file.txt', 'wc/dir' ], result.items.map(&:relative_path)
    assert_equal "txmt://open?url=file://#{File.realpath(@work)}/wc/file.txt", result.items.first.tm_url
  end

  def test_commit_result
    result = Subversion::CommitResult.new("Sending        file.txt\nTransmitting file data .\nCommitted revision 8.\n")
    assert result.commits?
    assert_equal 'Committed revision 8.', result.to_s
    assert_equal [ 'file.txt' ], result.files
    refute Subversion::CommitResult.new("\n").commits?
  end

  def test_esc
    assert_equal [ 'a', 'b@2x.png@' ], Subversion.esc([ 'a', Pathname.new('b@2x.png') ])
  end

  # ---- scripts -----------------------------------------------------------

  def test_run_accepts_pathnames
    # move.rb and rename.rb pass Pathname objects (they were Strings in 1.8).
    out, err, status = Open3.capture3(env, RbConfig.ruby, '-W:deprecated', '-e', <<~'RUBY', chdir: @work)
      require ENV['TM_BUNDLE_SUPPORT'] + '/lib/subversion'
      print Subversion.run('mv', Pathname.new('a b.txt'), 'dir/c.txt')
    RUBY
    assert status.success?, err
    assert_empty without_bundle_support_warnings(err)
    assert_equal '', out
    assert_equal [ 'mv', 'a b.txt', 'dir/c.txt' ], svn_args
  end

  def test_run_uses_english_messages
    fake('svn', "#!/bin/sh\necho \"messages=$LC_MESSAGES ctype=$LC_CTYPE all=${LC_ALL-unset}\"\n")
    code = "require ENV['TM_BUNDLE_SUPPORT'] + '/lib/subversion'; print Subversion.run('info')"
    out, err, status = Open3.capture3(env('LC_MESSAGES' => 'de_DE.UTF-8', 'LC_CTYPE' => 'en_US.UTF-8', 'LC_ALL' => nil), RbConfig.ruby, '-e', code)
    assert status.success?, err
    assert_equal "messages=C ctype=en_US.UTF-8 all=unset\n", out
    out, err, status = Open3.capture3(env('LC_ALL' => 'de_DE.UTF-8'), RbConfig.ruby, '-e', code)
    assert status.success?, err
    assert_equal "messages=C ctype=de_DE.UTF-8 all=unset\n", out
  end

  def test_status_view
    out, err, status = run_script('bin/status.rb', @work)
    assert_equal 205, status.exitstatus, err # exit_show_html
    assert_empty err
    assert_includes out, 'Status for “wc”'
    assert_match(%r{<td class="status_col modified">M</td>}, out)
    assert_match(%r{<td class="status_col unversioned">\?</td>}, out)
    assert_includes out, 'txmt://open?url=file:///repo/wc/new%20file.txt'
    assert_equal [ 'status', '--xml', @work ], svn_args
  end

  def test_log_view
    out, err, status = run_script('bin/log.rb', File.join(@work, 'file.txt'))
    assert_equal 205, status.exitstatus, err
    assert_empty err
    assert_match(/repo_url = "https[^"]*svn\.example\.com\/repo";/, out)
    assert_includes out, 'Fix &lt;things><br>'
    assert_includes out, 'Initial “import”'
    assert_match(/javascript:cat\('[^']*gone.txt','1'\)/, out) # deleted in r2: show r1
    assert_includes out, "Show Changes</a>"
  end

  def test_log_settings
    file = File.join(@work, 'file.txt')
    log_args = -> { svn_args.slice_before('info').first }
    out, err, status = run_script('bin/log.rb', file, extra: { 'TZ' => 'Europe/Berlin' })
    assert_equal 205, status.exitstatus, err
    assert_equal [ 'log', '--xml', '-l', '15', '--verbose', file ], log_args.call
    assert_includes out, '<td>2012-01-03 12:00:00 +0100 (Tue, 03 Jan 2012)</td>'

    FileUtils.rm_f(File.join(@dir, 'svn.args'))
    out, err, status = run_script('bin/log.rb', file, extra: { 'TM_SVN_LOG_LIMIT' => '0', 'TM_SVN_LOG_RANGE' => 'HEAD:1', 'TM_SVN_DATE_FORMAT' => '%d.%m.%Y', 'TZ' => 'UTC' })
    assert_equal 205, status.exitstatus, err
    assert_equal [ 'log', '--xml', '-r', 'HEAD:1', '--verbose', file ], log_args.call
    assert_includes out, '<td>03.01.2012</td>'
  end

  def test_info_view
    out, err, status = run_script('bin/info.rb', File.join(@work, 'file.txt'))
    assert_equal 205, status.exitstatus, err
    assert_empty err
    assert_includes out, '<h3>file.txt (r2)</h3>'
    assert_includes out, '<td>bob</td>'
  end

  def test_blame_view
    File.write(File.join(@dir, 'cat.out'), "line one\n<line> two\n")
    out, err, status = run_script('bin/blame.rb', File.join(@work, 'file.txt'), extra: { 'TM_LINE_NUMBER' => '2' })
    assert_equal 205, status.exitstatus, err
    assert_empty err
    assert_includes out, '<td class="namecol current_line">bob</td>'
    assert_includes out, '&lt;line> two'
    assert_includes out, 'title="Initial “import”"'
  end

  def test_update_view
    out, err, status = run_script('bin/update.rb', @work)
    assert_equal 205, status.exitstatus, err
    assert_empty err
    assert_includes out, 'Updated to r5'
    assert_includes out, '<td class="status_col updated">U</td>'
    assert_includes out, '>dir/new.txt</a>'
  end

  def test_tmsvn_dispatches_on_tmruby
    out, err, status = run_script('bin/tmsvn.rb', 'status', @work)
    assert_equal 205, status.exitstatus, err
    assert_includes out, 'Status for “wc”'
  end

  def test_cat
    out, err, status = run_script('bin/cat.rb', '--revision=3', File.join(@work, 'file.txt'))
    assert status.success?, err
    assert_equal "line one\n<line> two\n", out
    assert_equal [ 'cat', '--revision', '3', File.join(@work, 'file.txt') ], svn_args
  end

  # Fake mate: records its arguments and the content of the file it is given.
  def fake_mate
    fake('mate', "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\n' \"$arg\"; done > \"#{@dir}/mate.args\"\n" \
                 "for last; do :; done; cp \"$last\" \"#{@dir}/mate.content\"\n")
    File.join(@bin, 'mate')
  end

  def test_cat_to_mate
    out, err, status = run_script('bin/cat.rb', '--revision=3', '--send-to-mate', File.join(@work, 'file.txt'), extra: { 'TM_MATE' => fake_mate })
    assert status.success?, err
    assert_empty out
    args = File.read(File.join(@dir, 'mate.args')).split("\n")
    assert_equal [ '-w', '--name', 'file.txt (r3)' ], args[0..2]
    assert_equal 'file.txt', File.basename(args[3])
    refute_equal File.join(Dir.tmpdir, 'file.txt'), args[3] # not a fixed path shared by all revisions
    refute File.exist?(args[3]) # cleaned up when mate returns
    assert_equal "line one\n<line> two\n", File.read(File.join(@dir, 'mate.content'))
  end

  def test_diff_to_mate
    File.write(File.join(@dir, 'diff.out'), "Index: file.txt\n===\n--- file.txt\n+++ file.txt\n@@ -1 +1 @@\n-a\n+b\n")
    _, err, status = run_script('bin/diff.rb', '--revision=BASE', '--send-to-mate', File.join(@work, 'file.txt'), extra: { 'TM_MATE' => fake_mate })
    assert status.success?, err
    args = File.read(File.join(@dir, 'mate.args')).split("\n")
    assert_equal '-w', args[0]
    assert_match(/\Afile\.txt-.*\.diff\z/, File.basename(args[1]))
    assert_includes File.read(File.join(@dir, 'mate.content')), "-a\n+b\n"
  end

  def test_diff_to_stdout
    File.write(File.join(@dir, 'diff.out'), "Index: file.txt\n===\n--- file.txt\n+++ file.txt\n@@ -1 +1 @@\n-a\n+b\n")
    out, err, status = run_script('bin/diff.rb', '--revision=BASE', '--external', File.join(@work, 'file.txt'))
    assert status.success?, err
    assert_includes out, "-a\n+b\n"
    assert_equal [ 'diff', '-r', 'BASE', 'file.txt' ], svn_args
  end

  def test_format_status_seven_columns
    # svn 1.15: tree conflict with its details line, a repository lock, a summary.
    svn_status = <<~OUT
      A  +  C dir/x.txt
            >   local file edit, incoming file delete or move upon update
           K  file.txt
      ?       new <file>.txt
      Summary of conflicts:
        Tree conflicts: 1
    OUT
    out, err, status = run_script('format_status.rb', '--status', stdin: svn_status, extra: { 'WorkPath' => @work })
    assert status.success?, err
    assert_empty err
    rows = out.scan(%r{<tr class="[^"]*">.*?</tr>}m)
    assert_equal 6, rows.size
    assert_match(/title="Tree Conflict Conflict" id="status1">\s*C\s*</, rows[0])
    assert_includes rows[0], '>dir/x.txt</a>'
    assert_includes rows[1], '<div class="info">      &gt;   local file edit'
    assert_match(/title="Repository Lock Locked" id="status3">\s*K\s*</, rows[2])
    assert_includes rows[2], '>file.txt</a>'
    assert_includes rows[3], '>new &lt;file&gt;.txt</a>'
    assert_includes rows[4], '<div class="info">Summary of conflicts:'
    assert_includes rows[5], '<div class="info">  Tree conflicts: 1'
  end

  def test_commit_helper
    out, err, status = run_script('bin/commit_helper.rb', 'add', '/repo/wc')
    assert status.success?, err
    assert_equal "M:?:AM+LK\n", out
  end

  def test_format_status
    svn_status = "M       modified.txt\n?       new file.txt\nA  +    added.txt\nsvn: warning: something\n"
    out, err, status = run_script('format_status.rb', '--status', stdin: svn_status,
                                  extra: { 'TM_SELECTED_FILES' => "'#{@work}'" })
    assert status.success?, err
    assert_empty err
    assert_includes out, 'Status for &ldquo;wc&rdquo;'
    assert_match(/title="File Modified" id="status1">\s*M\s*</, out)
    assert_match(/title="History Added" id="status3">\s*\+\s*</, out)
    assert_includes out, %q{svnAddFile('&quot;new file.txt&quot;', 2, '&quot;new file.txt&quot;')}
    assert_includes out, '<div class="error">svn: warning: something'
    assert_includes out, "StatusMap['?'] = 'unknown'"
  end

  # ---- commands ----------------------------------------------------------

  # Run a command of the bundle with bash, like TextMate does. With
  # +fake_tmsvn+, Support/bin/tmsvn.rb is replaced by a fake that records its
  # arguments (commands that run in the background are waited for).
  def run_command (name, extra: {}, fake_tmsvn: true)
    path = Dir.glob(File.join(BUNDLE, 'Commands', "#{name}.{plist,tmCommand}")).first or flunk "no command #{name}"
    item = OSX::PropertyList.load(File.binread(path))
    File.write(File.join(@dir, 'command'), item['command'])
    File.chmod(0755, File.join(@dir, 'command'))
    support = SUPPORT
    if fake_tmsvn
      support = File.join(@dir, 'support')
      FileUtils.mkdir_p(File.join(support, 'bin'))
      File.write(File.join(support, 'bin', 'tmsvn.rb'), "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\n' \"$arg\"; done > \"#{@dir}/tmsvn.tmp\"\nmv \"#{@dir}/tmsvn.tmp\" \"#{@dir}/tmsvn.args\"\n")
      File.chmod(0755, File.join(support, 'bin', 'tmsvn.rb'))
    end
    env = env({ 'PATH' => [ @bin, ENV['PATH'] ].join(':'), 'TM_BUNDLE_SUPPORT' => support,
                'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT }.merge(extra))
    out, err, status = Open3.capture3(env, File.join(@dir, 'command'), chdir: @work)
    [ out, err, status ]
  end

  def tmsvn_args
    file = File.join(@dir, 'tmsvn.args')
    50.times { break if File.exist?(file); sleep 0.1 }
    File.read(file).split("\n")
  end

  def test_commands_fall_back_to_the_current_directory
    # Without a project, commands operate on the file’s directory.
    [ [ 'Commit', 'commit' ], [ 'Diff With Base', 'diff', '--revision=BASE' ], [ 'Diff With Latest', 'diff', '--revision=HEAD' ],
      [ 'Diff With Previous', 'diff', '--revision=PREV' ], [ 'Diff With Revision…', 'diff', '--revision=?' ],
      [ 'Info', 'info' ], [ 'Log XML', 'log' ], [ 'Update to Latest', 'update' ] ].each do |name, *args|
      FileUtils.rm_f(File.join(@dir, 'tmsvn.args'))
      _, err, status = run_command(name, extra: { 'TM_PROJECT_DIRECTORY' => nil })
      assert status.success?, "#{name}: #{err}"
      assert_equal [ *args, @work ], tmsvn_args.reject { |arg| arg == '--send-to-mate' }, name
    end
  end

  def test_commands_use_the_selected_files
    _, err, status = run_command('Info', extra: { 'TM_SELECTED_FILES' => "'#{@work}/a b.txt' '#{@work}/file.txt'" })
    assert status.success?, err
    assert_equal [ 'info', "#{@work}/a b.txt", "#{@work}/file.txt" ], tmsvn_args
  end

  CONFLICT_INFO_XML = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <info>
    <entry
       revision="3"
       kind="file"
       path="file.txt">
    <url>file:///repo/file.txt</url>
    <commit
       revision="3">
    <author>alice</author>
    <date>2012-01-03T11:00:00.000000Z</date>
    </commit>
    <conflict
       operation="update"
       type="text">
    <version
       side="source-left"
       kind="file"
       revision="2"/>
    <prev-base-file>WC/file.txt.r2</prev-base-file>
    <prev-wc-file>WC/file.txt.mine</prev-wc-file>
    <cur-base-file>WC/file.txt.r3</cur-base-file>
    </conflict>
    </entry>
    </info>
  XML

  # Dialog2 stand-in that logs its arguments and answers alerts with the first button.
  def fake_dialog
    fake('dialog', "#!/bin/sh\nprintf '%s ' \"$@\" >> \"#{@dir}/dialog.log\"; echo >> \"#{@dir}/dialog.log\"\n" \
                   "case \"$1\" in alert) echo '<plist version=\"1.0\"><dict><key>buttonClicked</key><integer>0</integer></dict></plist>';; esac\n")
  end

  def test_info_conflict
    entry = Subversion::Info::XmlParser.new(CONFLICT_INFO_XML).info.entries.first
    conflict = entry.text_conflict
    assert_equal [ 'update', 'WC/file.txt.r2', 'WC/file.txt.mine', 'WC/file.txt.r3' ],
                 [ conflict.operation, conflict.prev_base_file, conflict.prev_wc_file, conflict.cur_base_file ]
    assert_nil Subversion::Info::XmlParser.new(INFO_XML).info.entries.first.text_conflict
  end

  def test_resolve_with_filemerge
    File.write(File.join(@dir, 'info.out'), CONFLICT_INFO_XML.gsub('WC', @work))
    fake('opendiff', "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\n' \"$arg\"; done > \"#{@dir}/opendiff.args\"\n")
    fake_dialog
    _, err, status = run_command('Resolve Conflicts With FileMerge…', fake_tmsvn: false)
    assert status.success?, err
    assert_empty err
    file = File.join(@work, 'file.txt')
    assert_equal [ "#{file}.r3", "#{file}.mine", '-ancestor', "#{file}.r2", '-merge', file ], File.read(File.join(@dir, 'opendiff.args')).split("\n")
    assert_equal [ 'info', '--xml', 'file.txt' ], svn_args
    refute File.exist?(File.join(@dir, 'dialog.log'))
  end

  def test_resolve_with_filemerge_reports_errors
    fake_dialog
    _, err, status = run_command('Resolve Conflicts With FileMerge…', fake_tmsvn: false) # INFO_XML: no conflict
    assert status.success?, err
    assert_match(/alert .*No Text Conflict/, File.read(File.join(@dir, 'dialog.log')))

    File.write(File.join(@dir, 'info.out'), CONFLICT_INFO_XML.gsub('WC', @work))
    FileUtils.rm_f(File.join(@dir, 'dialog.log'))
    fake('opendiff', "#!/bin/sh\necho \"xcode-select: error: tool 'opendiff' requires Xcode\" >&2\nexit 1\n")
    _, err, status = run_command('Resolve Conflicts With FileMerge…', fake_tmsvn: false)
    assert status.success?, err
    assert_match(/alert .*FileMerge Failed.*requires Xcode/, File.read(File.join(@dir, 'dialog.log')))
  end

  def test_resolved_uses_svn_resolve
    fake('dialog', "#!/bin/sh\ncat >/dev/null\n")
    _, err, status = run_script('bin/resolved.rb', File.join(@work, 'file.txt'), File.join(@work, 'a@2x.png'))
    assert status.success?, err
    assert_equal [ 'resolve', '--accept', 'working', File.join(@work, 'file.txt'), File.join(@work, 'a@2x.png@') ], svn_args

    FileUtils.rm_f(File.join(@dir, 'svn.args'))
    out, err, status = run_script('bin/commit_helper.rb', 'resolve', '--accept', 'working', '/repo/wc')
    assert status.success?, err
    assert_equal "M:?:AM+LK\n", out
    assert_equal [ 'resolve', '--accept', 'working', '/repo/wc', 'status', '--xml', '/repo/wc' ], svn_args
    refute_match(/\bresolved\b/, File.read(File.join(SUPPORT, 'lib', 'operation_helper', 'commit_transaction.rb')))
  end

  # ---- revision chooser (View Revision…, Diff With Revision…, Diff Revisions…)

  # Dialog2 stand-in: logs its arguments; request_item (nib) answers with the
  # queued items ('' = cancel, /re/ = the first item matching), alerts with
  # the first button, progress windows open and close.
  FAKE_DIALOG = <<~'RUBY'
    require "#{ENV['TM_SUPPORT_PATH']}/lib/osx/plist"
    File.open(ENV['SVN_TEST_DIALOG_LOG'], 'a') { |f| f.puts ARGV.join(' ') }
    case ARGV[0]
    when 'nib'
      if ARGV[1] == '--load'
        File.write("#{ENV['SVN_TEST_DIALOG_LOG']}.model", ARGV[ARGV.index('--model') + 1])
        print 'token'
      else
        queue = File.readlines(ENV['SVN_TEST_DIALOG_QUEUE'], chomp: true)
        File.write(ENV['SVN_TEST_DIALOG_QUEUE'], queue.drop(1).map { |line| "#{line}\n" }.join)
        answer = queue.first.to_s
        if answer =~ %r{\A/(.+)/\z}
          answer = OSX::PropertyList.load(File.read("#{ENV['SVN_TEST_DIALOG_LOG']}.model"))['items'].grep(Regexp.new($1)).first
        end
        print({ 'eventInfo' => answer.empty? ? {} : { 'returnArgument' => [ answer ] } }.to_plist)
      end
    when 'alert' then print({ 'buttonClicked' => 0 }.to_plist)
    when '-a'    then STDIN.read; print 'token'
    when '-t'    then STDIN.read
    end
  RUBY

  def run_chooser (script, *args, answers: [])
    fake('dialog', "#!#{RbConfig.ruby}\n#{FAKE_DIALOG}")
    File.write(File.join(@dir, 'dialog.queue'), answers.map { |answer| "#{answer}\n" }.join)
    run_script(script, *args, extra: { 'SVN_TEST_DIALOG_LOG' => File.join(@dir, 'dialog.log'), 'SVN_TEST_DIALOG_QUEUE' => File.join(@dir, 'dialog.queue'),
                                       'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT, 'TZ' => 'UTC', 'TM_MATE' => fake_mate })
  end

  def dialog_log
    File.exist?(File.join(@dir, 'dialog.log')) ? File.read(File.join(@dir, 'dialog.log')) : ''
  end

  REV = { '2' => 'r2  2012-01-03  bob — Fix <things>', '1' => 'r1  2012-01-02  alice — Initial “import”' }

  def test_view_revision
    file = File.join(@work, 'file.txt')
    out, err, status = run_chooser('bin/cat.rb', '--revision=?', '--send-to-mate', file, answers: [ REV['1'] ])
    assert status.success?, err
    assert_empty out
    assert_equal [ 'log', '--xml', file, 'cat', '--revision', '1', file ], svn_args
    assert_match(/^nib --load .*\/RequestItem\.nib/, dialog_log)
    assert_includes dialog_log, 'View revision of “file.txt”:'
    assert_includes dialog_log, 'r2  2012-01-03  bob — Fix &lt;things&gt;' # newest first, first line of the message
    assert_operator dialog_log.index('r2  '), :<, dialog_log.index('r1  ')
    assert_equal [ '-w', '--name', 'file.txt (r1)' ], File.read(File.join(@dir, 'mate.args')).split("\n")[0..2]
  end

  def test_diff_with_revision
    File.write(File.join(@dir, 'diff.out'), "Index: file.txt\n===\n--- file.txt\n+++ file.txt\n@@ -1 +1 @@\n-a\n+b\n")
    _, err, status = run_chooser('bin/diff.rb', '--revision=?', '--send-to-mate', File.join(@work, 'file.txt'), answers: [ REV['2'] ])
    assert status.success?, err
    assert_equal [ 'diff', '-r', '2', 'file.txt' ], svn_args.drop(3)
    assert_includes dialog_log, 'Diff “file.txt” with revision:'
    assert_includes File.read(File.join(@dir, 'mate.content')), "-a\n+b\n"
  end

  def test_diff_revisions
    File.write(File.join(@dir, 'diff.out'), "Index: file.txt\n===\n--- file.txt\n+++ file.txt\n@@ -1 +1 @@\n-a\n+b\n")
    _, err, status = run_chooser('bin/diff.rb', '--revision=:', '--send-to-mate', File.join(@work, 'file.txt'), answers: [ REV['2'] ])
    assert status.success?, err
    assert_equal [ 'diff', '-r', '1:2', 'file.txt' ], svn_args.drop(3) # older first; the second list had one revision left
    assert_equal 1, dialog_log.scan(/^nib --load/).size
    assert_includes dialog_log, 'First revision of “file.txt” to compare:'
  end

  def test_revision_chooser_cancelled
    [ [ 'bin/cat.rb', '--revision=?' ], [ 'bin/diff.rb', '--revision=?' ], [ 'bin/diff.rb', '--revision=:' ] ].each do |script, arg|
      FileUtils.rm_f(File.join(@dir, 'svn.args'))
      out, err, status = run_chooser(script, arg, '--send-to-mate', File.join(@work, 'file.txt'), answers: [ '' ])
      assert status.success?, "#{script} #{arg}: #{err}"
      assert_empty out
      assert_equal [ 'log', '--xml', File.join(@work, 'file.txt') ], svn_args, "#{script} #{arg} ran svn after cancelling"
    end
  end

  def test_revision_chooser_without_enough_revisions
    File.write(File.join(@dir, 'log.out'), "<?xml version=\"1.0\"?>\n<log>\n</log>\n")
    _, err, status = run_chooser('bin/cat.rb', '--revision=?', File.join(@work, 'file.txt'))
    assert status.success?, err
    assert_match(/^alert .*No Revisions/, dialog_log)
    assert_equal [ 'log', '--xml', File.join(@work, 'file.txt') ], svn_args

    File.write(File.join(@dir, 'log.out'), LOG_XML.sub(/<logentry revision="1">.*<\/logentry>/m, ''))
    FileUtils.rm_f([ File.join(@dir, 'dialog.log'), File.join(@dir, 'svn.args') ])
    _, err, status = run_chooser('bin/diff.rb', '--revision=:', File.join(@work, 'file.txt'))
    assert status.success?, err
    assert_match(/^alert .*Not Enough Revisions/, dialog_log)
    refute_match(/^nib/, dialog_log)
  end

  def test_revision_commands
    [ [ 'View Revision…', 'cat', '--revision=?' ], [ 'Diff With Revision…', 'diff', '--revision=?' ], [ 'Diff Revisions…', 'diff', '--revision=:' ] ].each do |name, *args|
      FileUtils.rm_f(File.join(@dir, 'tmsvn.args'))
      _, err, status = run_command(name)
      assert status.success?, "#{name}: #{err}"
      assert_equal args, tmsvn_args.first(2), name
    end
    refute Dir.exist?(File.join(SUPPORT, 'nibs')), 'the Dialog1 RevisionSelector.nib is gone'
  end

  def test_library_debug_entry_points
    # The views open their HTML with the default browser (not Safari).
    fake('open', "#!/bin/sh\ncp \"$1\" \"#{@dir}/opened.html\"\n")
    out, err, status = run_script('lib/view/info_html.rb', stdin: INFO_XML)
    assert status.success?, err
    assert_empty out
    assert_includes File.read(File.join(@dir, 'opened.html')), '<h3>file.txt (r2)</h3>'

    out, err, status = run_script('lib/view/log_html.rb', 'file.txt')
    assert status.success?, err
    assert_includes File.read(File.join(@dir, 'opened.html')), 'Initial “import”'

    { 'log' => [ LOG_XML, /revisions: 1,2/ ], 'status_listing' => [ STATUS_XML, /commit_window_code_string: M:\?:AM\+LK/ ],
      'commit_result' => [ "Sending        file.txt\nTransmitting file data .\nCommitted revision 8.\n", /files: \["file.txt"\]/ ] }.each do |model, (input, expected)|
      out, err, status = run_script("lib/model/#{model}.rb", stdin: input)
      assert status.success?, "#{model}: #{err}"
      assert_match expected, out
    end
    Dir.glob(File.join(SUPPORT, '**', '*.rb')).each { |path| refute_match(/Safari/, File.read(path), path) }
  end

  def test_menu_lists_existing_commands
    info = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'info.plist')))
    uuids = Dir.glob(File.join(BUNDLE, '{Commands,Snippets,Macros}', '*')).map { |path| OSX::PropertyList.load(File.binread(path))['uuid'] }
    menu = info['mainMenu']
    listed = (menu['items'] + menu['submenus'].values.flat_map { |submenu| submenu['items'] }).grep_v(/\A-+\z/) - menu['submenus'].keys
    assert_empty listed - uuids, 'menu items without a command'
    assert_empty uuids - listed, 'commands missing from the menu'
  end

  def test_no_dead_links
    text = File.read(File.join(BUNDLE, 'info.plist')) + File.read(File.join(BUNDLE, 'Commands', 'Help.plist'))
    refute_match(/tigris\.org|orcaware|ssel\.vub|developer\.apple\.com/, text)
    assert_includes text, 'https://subversion.apache.org/'
  end

  def test_no_svnmerge
    # svnmerge.py (Python 2) is dead; Subversion has tracked merges itself since 1.5.
    Dir.glob(File.join(BUNDLE, '**', '*')).select { |path| File.file?(path) }.each do |path|
      refute_match(/svnmerge/i, File.binread(path).force_encoding('UTF-8').scrub, path)
    end
  end

  def test_commands_use_tmruby
    BundlesTest.ruby_sources(BUNDLE) # sanity: bundle parses
    Dir.glob(File.join(BUNDLE, 'Commands', '*')).each do |path|
      refute_match(/ruby18|ruby20/, File.read(path), path)
    end
  end
end

# The same scripts against a real repository, when Subversion is installed
# ($TM_SVN, or svn and svnadmin on PATH).
class TestSubversionWithSvn < Minitest::Test
  BUNDLE  = TestSubversion::BUNDLE
  SUPPORT = TestSubversion::SUPPORT

  SVN      = ENV['TM_SVN'] || [ *ENV['PATH'].split(':'), '/opt/homebrew/bin', '/usr/local/bin' ].map { |dir| File.join(dir, 'svn') }.find { |path| File.executable?(path) }
  SVNADMIN = SVN && File.join(File.dirname(SVN), 'svnadmin')

  def setup
    skip 'Subversion not installed' unless SVN && File.executable?(SVNADMIN)
    @dir  = File.realpath(Dir.mktmpdir('svn_real_test'))
    @bin  = File.join(@dir, 'bin')
    @work = File.join(@dir, 'wc')
    FileUtils.mkdir_p(@bin)
    fake('dialog', "#!/bin/sh\ncat >/dev/null\ncase \"$1\" in -a) echo 1;; esac\n") # progress windows
    svn!(SVNADMIN, 'create', File.join(@dir, 'repo'))
    svn!(SVN, 'checkout', "file://#{@dir}/repo", @work)
    File.write(File.join(@work, 'file.txt'), "one\ntwo\n")
    svn!(SVN, 'add', File.join(@work, 'file.txt'))
    svn!(SVN, 'commit', '-m', 'Initial <import>', @work)
    File.write(File.join(@work, 'file.txt'), "one\nTWO!\n")
    svn!(SVN, 'commit', '-m', '', @work)
    svn!(SVN, 'update', @work)
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def env (extra = {})
    {
      'TM_BUNDLE_SUPPORT'    => SUPPORT,
      'TM_SUPPORT_PATH'      => BundleSupportTest::SUPPORT,
      'TM_BUNDLED_RUBY'      => RbConfig.ruby,
      'PATH'                 => [ @bin, File.join(SUPPORT, 'bin'), File.join(BundleSupportTest::SUPPORT, 'bin'), ENV['PATH'] ].join(':'),
      'TM_SVN'               => SVN,
      'DIALOG'               => File.join(@bin, 'dialog'),
      'TM_THEME_PATH'        => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
      'HOME'                 => @dir,
      'LC_CTYPE'             => 'en_US.UTF-8',
      'LC_ALL'               => nil,
      # svn waits up to a second after changing working files so timestamps
      # differ; skip that (the tests give every change a new file size instead)
      'SVN_I_LOVE_CORRUPTED_WORKING_COPIES_SO_DISABLE_SLEEP_FOR_TIMESTAMPS' => 'yes',
      'TM_FILEPATH'          => File.join(@work, 'file.txt'),
      'TM_DIRECTORY'         => @work,
      'TM_PROJECT_DIRECTORY' => @work,
      'TM_SELECTED_FILES'    => nil,
    }.merge(extra)
  end

  def svn! (*cmd)
    out, status = Open3.capture2e(env, *cmd)
    raise "#{cmd.join(' ')} failed:\n#{out}" unless status.success?
    out
  end

  def fake (name, script)
    File.write(File.join(@bin, name), script)
    File.chmod(0755, File.join(@bin, name))
  end

  def run_script (script, *args, stdin: '', extra: {})
    Open3.capture3(env(extra), RbConfig.ruby, '--', File.join(SUPPORT, script), *args, stdin_data: stdin, chdir: @work)
  end

  def test_status_log_info_blame
    File.write(File.join(@work, 'file.txt'), "one\nTWO\nthree\n")
    File.write(File.join(@work, 'new file.txt'), "new\n")
    out, err, status = run_script('bin/status.rb', @work)
    assert_equal 205, status.exitstatus, err
    assert_match(%r{<td class="status_col modified">M</td>}, out)
    assert_match(%r{<td class="status_col unversioned">\?</td>}, out)

    out, err, status = run_script('bin/log.rb', File.join(@work, 'file.txt'))
    assert_equal 205, status.exitstatus, err
    assert_includes out, 'Initial &lt;import>'
    assert_match(%r{<th>Message:</th>\s*<td class="msg_field">\s*</td>}, out) # the empty message
    assert_match(/<td>\d{4}-\d\d-\d\d \d\d:\d\d:\d\d [-+]\d{4} \(\w{3}, /, out)

    out, err, status = run_script('bin/info.rb', File.join(@work, 'file.txt'))
    assert_equal 205, status.exitstatus, err
    assert_includes out, '<h3>file.txt (r2)</h3>'

    out, err, status = run_script('bin/blame.rb', File.join(@work, 'file.txt'), extra: { 'TM_LINE_NUMBER' => '1' })
    assert_equal 205, status.exitstatus, err
    assert_includes out, '<tr title="Initial &lt;import&gt;">'
    assert_includes out, '>TWO!</td>'

    svn_status, = Open3.capture2(env, SVN, 'status', @work)
    out, err, status = run_script('format_status.rb', '--status', stdin: svn_status, extra: { 'WorkPath' => @work })
    assert status.success?, err
    assert_includes out, '>file.txt</a>'
    assert_includes out, '>new file.txt</a>'
  end

  def test_update_conflict_and_resolve
    other = File.join(@dir, 'other')
    svn!(SVN, 'checkout', "file://#{@dir}/repo", other)
    File.write(File.join(other, 'file.txt'), "one\nzwei!!!\n")
    svn!(SVN, 'commit', '-m', 'Theirs', other)
    File.write(File.join(@work, 'file.txt'), "one\nmine!!\n")

    out, err, status = run_script('bin/update.rb', @work, extra: { 'LC_MESSAGES' => 'de_DE.UTF-8' })
    assert_equal 205, status.exitstatus, err
    assert_includes out, 'Updated to r3'
    assert_includes out, '<td class="status_col conflicted">C</td>'

    fake('opendiff', "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\n' \"$arg\"; done > \"#{@dir}/opendiff.args\"\n")
    _, err, status = run_script('bin/filemerge.rb', File.join(@work, 'file.txt'))
    assert status.success?, err
    file = File.join(@work, 'file.txt')
    assert_equal [ "#{file}.r3", "#{file}.mine", '-ancestor', "#{file}.r2", '-merge', file ], File.read(File.join(@dir, 'opendiff.args')).split("\n")

    fake('dialog', "#!/bin/sh\ncat >/dev/null\n")
    _, err, status = run_script('bin/resolved.rb', file)
    assert status.success?, err
    assert_equal '', svn!(SVN, 'status', '-q', @work).lines.grep(/^C/).join
  end

  def test_view_and_diff_revisions
    fake('dialog', "#!#{RbConfig.ruby}\n#{TestSubversion::FAKE_DIALOG}")
    fake('mate', "#!/bin/sh\nfor last; do :; done; cat \"$last\" >> \"#{@dir}/mate.content\"\n")
    File.write(File.join(@dir, 'dialog.queue'), "/^r1 .* — Initial <import>$/\n/^r2 /\n")
    extra = { 'SVN_TEST_DIALOG_LOG' => File.join(@dir, 'dialog.log'), 'SVN_TEST_DIALOG_QUEUE' => File.join(@dir, 'dialog.queue'), 'TM_MATE' => File.join(@bin, 'mate') }
    _, err, status = run_script('bin/cat.rb', '--revision=?', '--send-to-mate', File.join(@work, 'file.txt'), extra: extra)
    assert status.success?, err
    assert_equal "one\ntwo\n", File.read(File.join(@dir, 'mate.content'))

    _, err, status = run_script('bin/diff.rb', '--revision=:', '--send-to-mate', File.join(@work, 'file.txt'), extra: extra)
    assert status.success?, err
    assert_includes File.read(File.join(@dir, 'mate.content')), "-two\n+TWO!\n"
  end

  def test_commit
    File.write(File.join(@work, 'file.txt'), "changed\n")
    fake('commit_window', "#!/bin/sh\necho \"-m 'From the bundle'\"\n")
    out, err, status = run_script('bin/commit.rb', '--output=plaintext', @work, extra: { 'CommitWindow' => File.join(@bin, 'commit_window') })
    assert status.success?, err
    assert_includes out, 'Committed revision 3.'
    assert_includes svn!(SVN, 'log', '-r', '3', @work), 'From the bundle'
  end
end
