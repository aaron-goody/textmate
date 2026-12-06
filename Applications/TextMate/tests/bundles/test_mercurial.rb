require_relative 'helper'
require 'fileutils'
require 'tmpdir'
require 'erb'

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
end
