require_relative 'helper'
require 'tempfile'
require 'tmpdir'

# TextMate bundle: Create HTML / CSS from the document and theme
# (Support/lib/doctohtml.rb) and Copy as RTF (Support/lib/copy_as_rtf.rb),
# run the way TextMate runs commands, with fake $DIALOG, $TM_QUERY and pbcopy;
# Paste as Gist with a fake gh and open.
class TestTextMateBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'TextMate.tmbundle')

  THEME = {
    'name'     => 'Test Théme',
    'comment'  => 'For tests',
    'settings' => [
      { 'settings' => { 'background' => '#FFFFFF', 'foreground' => '#000000FF', 'selection' => '#3366CC80' } },
      { 'name' => 'Comment', 'scope' => 'comment', 'settings' => { 'foreground' => '#808080', 'fontStyle' => 'italic' } },
      { 'name' => 'Keyword', 'scope' => 'keyword.control, storage -storage.modifier', 'settings' => { 'foreground' => '#0000FF', 'fontStyle' => 'bold underline' } },
      { 'name' => 'String', 'scope' => 'string.quoted', 'settings' => { 'foreground' => '#00800080', 'background' => '#FFEEEE' } },
      { 'name' => 'No scope', 'settings' => { 'foreground' => '#123456' } },
    ],
  }

  # XML input as TextMate sends it with inputFormat = xml
  INPUT = %{<source.ruby><keyword.control.def.ruby>def</keyword.control.def.ruby> f\n\t<string.quoted.double.ruby>"a\\\\b {x} é &amp; &lt;"</string.quoted.double.ruby> <comment.line>#\tc</comment.line>\n<>end</source.ruby>\n}

  def setup
    @dir = Dir.mktmpdir
    @theme = File.join(@dir, 'Test.tmTheme')
    File.write(@theme, THEME.to_plist)
    @log = File.join(@dir, 'log')
    write_script('dialog', <<~SH)
      #!/bin/sh
      echo "dialog $*" >> '#{@log}'
      case "$1" in
        -a) cat >/dev/null; echo 1;;
        -t*) cat >/dev/null;;
        alert) printf '<plist version="1.0"><dict><key>buttonClicked</key><integer>%s</integer></dict></plist>' "${ALERT_BUTTON:-0}";;
      esac
      exit 0
    SH
    write_script('tm_query', "#!/bin/sh\ncase \"$2\" in fontName) echo 'Bitstream Vera Sans Mono';; fontSize) echo 13.0;; esac\n")
    write_script('pbcopy', "#!/bin/sh\ncat >> '#{@dir}/clipboard'\n")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write_script (name, body)
    path = File.join(@dir, name)
    File.write(path, body)
    File.chmod(0755, path)
    path
  end

  def run_command (name, stdin = '', env = {})
    code = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', name)))['command']
    env = {
      'TM_SUPPORT_PATH'       => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT'     => File.join(BUNDLE, 'Support'),
      'TM_BUNDLED_RUBY'       => RbConfig.ruby,
      'PATH'                  => "#{@dir}:#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}",
      'LANG'                  => 'en_US.UTF-8',
      'DIALOG'                => File.join(@dir, 'dialog'),
      'TM_QUERY'              => File.join(@dir, 'tm_query'),
      'TM_CURRENT_THEME_PATH' => @theme,
      'TM_TAB_SIZE'           => '4',
      'TM_FILENAME'           => 'test.rb',
    }.merge(env)
    script = File.join(@dir, 'command')
    File.write(script, code)
    File.chmod(0700, script)
    out, err, status = Open3.capture3(env, [ script, script ], stdin_data: stdin)
    assert status.success?, "#{name} failed (#{status.exitstatus}): #{err}"
    assert_empty err, name
    out
  end

  def test_create_css_from_theme
    css = run_command('Create CSS from Theme.plist')
    assert_includes css, " * Test Théme\n * For tests\n"
    assert_includes css, "font-family: \"Bitstream Vera Sans Mono\", monospace;\n\tfont-size: 13px;"
    assert_includes css, "pre.textmate-source.test_th_me {\n\tcolor: rgba(0, 0, 0, 1.00);\n\tbackground-color: #FFFFFF;\n}"
    assert_includes css, "pre.textmate-source.test_th_me ::selection {\n\tbackground-color: rgba(51, 102, 204, 0.50);\n}"
    assert_includes css, "/* Comment */\npre.textmate-source.test_th_me .comment {\n\tcolor: #808080;\n\tfont-style: italic;\n}"
    assert_includes css, "/* Keyword */\npre.textmate-source.test_th_me .keyword_control, pre.textmate-source.test_th_me .storage {\n\tcolor: #0000FF;\n\ttext-decoration: underline;\n\tfont-weight: bold;\n}"
    assert_includes css, ".string_quoted {\n\tcolor: rgba(0, 128, 0, 0.50);\n\tbackground-color: #FFEEEE;\n}"
    refute_includes css, 'No scope'
  end

  def test_create_html
    html = run_command('Create HTML from Document : Selection.plist', INPUT)
    assert html.start_with?(%{<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN">\n<head>})
    assert_includes html, '<title>test.rb</title>'
    assert_includes html, '/* Comment */'
    assert_includes html, %{<pre class="textmate-source test_th_me"><span class="source source_ruby"><span class="keyword keyword_control keyword_control_def keyword_control_def_ruby">def</span> f\n}
    # tabs expanded by column (ignoring markup, entities count as one), entities kept
    assert_includes html, %{\n    <span class="string string_quoted string_quoted_double string_quoted_double_ruby">"a\\\\b {x} é &amp; &lt;"</span> <span class="comment comment_line">#  c</span>\nend</span></pre>\n</body>\n</html>}
    assert_includes File.read(@log), 'dialog -a'

    selection = run_command('Create HTML from Document : Selection.plist', INPUT, 'TM_SELECTED_TEXT' => 'x')
    assert selection.start_with?('<pre class="textmate-source">')
    refute_includes selection, '<head>'
  end

  def test_create_html_with_line_numbers
    html = run_command('Create HTML from Document : Selection with Lines.plist', INPUT, 'TM_SELECTED_TEXT' => 'x')
    lines = html.lines
    assert_equal 3, lines.size
    assert lines[0].start_with?(%{<pre class="textmate-source"><span class='linenum'>    1</span> <span class="source source_ruby">})
    assert lines[1].start_with?(%{<span class='linenum'>    2</span>     <span class="string})
    assert lines[2].start_with?(%{<span class='linenum'>    3</span> end</span>})
  end

  # =================
  # = Paste as Gist =
  # =================

  PASTE = 'Paste Selection : Document as Gist….tmCommand'

  # The command detaches; wait for the forked process to write +file+.
  def wait_for (file, timeout: 10)
    deadline = Time.now + timeout
    sleep 0.05 until File.exist?(file) || Time.now > deadline
    assert File.exist?(file), "timed out waiting for #{File.basename(file)}"
    sleep 0.1
    File.read(file)
  end

  def paste_env (extra = {})
    app = File.join(@dir, 'TextMate.app')
    unless File.exist?(app)
      FileUtils.mkdir_p(File.join(app, 'Contents', 'SharedSupport'))
      File.symlink(BundlesTest::DIR, File.join(app, 'Contents', 'SharedSupport', 'Bundles'))
    end
    gh = write_script('gh', <<~SH)
      #!/bin/sh
      printf '%s\\n' "$@" > '#{@dir}/gh_args'
      cat > '#{@dir}/gh_stdin'
      if [ -n "$GH_FAIL" ]; then echo "$GH_FAIL" >&2; exit 1; fi
      echo '- Creating gist' >&2
      echo 'https://gist.github.com/someone/0123abcd'
    SH
    write_script('open', "#!/bin/sh\nprintf '%s' \"$1\" > '#{@dir}/opened'\n")
    { 'TM_GH' => gh, 'TM_APP_PATH' => app, 'HOME' => @dir, 'TM_SCOPE' => 'source.ruby string.quoted' }.merge(extra)
  end

  def test_paste_secret_gist
    text = "def f\n  “x”\nend\n"
    out = run_command(PASTE, text, paste_env('TM_FILENAME' => nil, 'TM_SELECTED_TEXT' => text))
    assert_empty out
    assert_equal 'https://gist.github.com/someone/0123abcd', wait_for(File.join(@dir, 'opened'))
    assert_equal %w[ gist create --filename untitled.rb - ], File.read(File.join(@dir, 'gh_args')).split("\n")
    assert_equal text, File.read(File.join(@dir, 'gh_stdin'))
    assert_equal 'https://gist.github.com/someone/0123abcd', File.read(File.join(@dir, 'clipboard'))
    assert_match(/^dialog alert --alertStyle informational --title Paste Selection as Gist --body Create a GitHub gist named “untitled\.rb”/, File.read(@log))
  end

  def test_paste_public_gist
    run_command(PASTE, 'x', paste_env('ALERT_BUTTON' => '1'))
    wait_for(File.join(@dir, 'opened'))
    assert_equal %w[ gist create --filename test.rb --public - ], File.read(File.join(@dir, 'gh_args')).split("\n")
    assert_match(/--title Paste Document as Gist/, File.read(@log))
  end

  def test_paste_cancelled
    run_command(PASTE, 'x', paste_env('ALERT_BUTTON' => '2'))
    wait_for(@log)
    sleep 0.5
    refute File.exist?(File.join(@dir, 'gh_args'))
    refute File.exist?(File.join(@dir, 'opened'))
  end

  def test_paste_gh_error
    run_command(PASTE, 'x', paste_env('GH_FAIL' => 'To get started with GitHub CLI, please run:  gh auth login'))
    deadline = Time.now + 10
    sleep 0.05 until (File.exist?(@log) && File.read(@log).include?('alertStyle warning')) || Time.now > deadline
    assert_match(/^dialog alert --alertStyle warning --title Could Not Create Gist --body To get started with GitHub CLI, please run:  gh auth login\n/, File.read(@log))
    refute File.exist?(File.join(@dir, 'opened'))
  end

  def test_paste_without_gh
    code = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', PASTE)))['command']
    script = write_script('command', code)
    env = paste_env('TM_GH' => File.join(@dir, 'no-gh'), 'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT, 'TM_BUNDLED_RUBY' => RbConfig.ruby,
                    'PATH' => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}", 'DIALOG' => File.join(@dir, 'dialog'))
    _, err, status = Open3.capture3(env, script, stdin_data: 'x')
    assert_equal 206, status.exitstatus
    assert_match(/\APasting online creates a GitHub gist with the GitHub CLI \(gh\), which was not found\./, err)
  end

  def test_copy_as_rtf
    rtf = run_command('Copy as RTF.tmCommand', INPUT)
    assert_equal "hi\n" + rtf, File.read(File.join(@dir, 'clipboard'))
    assert rtf.start_with?("{\\rtf\n{\\fonttbl {\\f0 \"Bitstream Vera Sans Mono\";}}\n")
    assert_includes rtf, '{\\colortbl\\red0\\green0\\blue0;\\red0\\green0\\blue0;\\red128\\green128\\blue128;\\red0\\green0\\blue255;\\red0\\green128\\blue0;}'
    assert_includes rtf, '\\f0\\fs26 '
    assert_includes rtf, '{\\cf3\\b def}'                      # keyword: color 3, bold
    assert_includes rtf, '{\\cf4 "a\\\\\\\\b \\{x\\} é & <"}'  # escaped for RTF, entities decoded
    assert_includes rtf, '{\\cf2 #  c}'                        # comment, tab expanded
    assert_includes rtf, "\\line\n"
  end
end
