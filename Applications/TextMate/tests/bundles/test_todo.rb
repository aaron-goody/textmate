require_relative 'helper'
require 'tmpdir'

class TestTODOBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'TODO.tmbundle')

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  # HOME is a temp dir holding a TextMate preferences file (binary plist)
  # with the given settings.
  def run_command (name, stdin: '', env: {}, prefs: {})
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      FileUtils.mkdir_p(File.join(tmp, 'Library', 'Preferences'))
      File.binwrite(File.join(tmp, 'Library', 'Preferences', 'com.macromates.TextMate.plist'), prefs.to_plist(:binary1))
      full_env = {
        'HOME'              => tmp,
        'TMPDIR'            => tmp,
        'TM_APP_IDENTIFIER' => 'com.macromates.TextMate',
        'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
        'TM_BUNDLED_RUBY'   => RbConfig.ruby,
        'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
        'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
        'BASH_ENV'          => BundleSupportTest.lib('bash_init.sh'),
        'TM_BASH_INIT'      => File.join(tmp, 'none'),
        'TM_DIRECTORY'      => tmp,
        'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        'LC_CTYPE'          => 'en_US.UTF-8',
        'RUBYLIB'           => BundleSupportTest.lib(''),
        'TM_CMARK'          => ENV['TM_CMARK'], # cmark-gfm from the build directory, for the Help page
      }.merge(env)
      out, err, status = Open3.capture3(full_env.compact, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
      [ out.force_encoding('UTF-8'), err, status ]
    end
  end

  def make_project (dir, c_file = 'x.c')
    File.write(File.join(dir, 'main.rb'), "x = 1\n# TODO: write <more> tests\n# FIXME, broken & slow\n")
    FileUtils.mkdir_p(File.join(dir, 'sub dir'))
    File.write(File.join(dir, 'sub dir', c_file), "/* CHANGED: renamed */\n// see <rdar://problem/1234> here\n")
    File.binwrite(File.join(dir, 'latin1.txt'), "caf\xE9\nTODO: l\xE4tin\n")
    File.write(File.join(dir, 'ignored.txt'), "TODO: hidden\n")
  end

  def test_non_ascii_file_names
    Dir.mktmpdir do |dir|
      make_project(dir, 'ünï.c')
      out, err, status = run_command('Show TODO List', env: { 'TM_PROJECT_DIRECTORY' => dir })
      assert status.success?, err
      # links are percent-encoded per byte
      assert_includes out, "txmt://open/?url=file://#{dir.gsub("-", "%2D")}/sub%20dir/%C3%BCn%C3%AF.c&amp;line=1"
    end
  end

  def test_show_todo_list
    Dir.mktmpdir do |dir|
      make_project(dir)
      out, err, status = run_command('Show TODO List', env: { 'TM_PROJECT_DIRECTORY' => dir, 'TM_TODO_IGNORE' => 'ignored' })
      assert status.success?, err
      assert_empty err

      assert_includes out, 'box.innerHTML = "5";'
      assert_includes out, '<h3 id="heading_TODO"><a id="jump_to_TODO">TODO</a></h3>'
      assert_includes out, 'write &lt;more&gt; tests'
      assert_includes out, 'broken &amp; slow'
      assert_includes out, 'renamed'
      assert_includes out, 'l�tin'
      refute_includes out, 'TODO: hidden'
      assert_includes out, "txmt://open/?url=file://#{dir.gsub("-", "%2D")}/sub%20dir/x.c&amp;line=1"
      assert_includes out, "txmt://open/?url=file://#{dir.gsub("-", "%2D")}/main.rb&amp;line=2"
      # radar links are rendered as links
      assert_includes out, '&lt;<a href="https://openradar.appspot.com/1234" target="_blank">rdar://1234</a>&gt; here'
      assert_includes out, '.bg_FIXME {background-color: #A00000;'
      assert_includes out, 'window["_todo"]["FIXME"][0] = "broken &amp; slow";'
    end
  end

  def test_custom_markers
    Dir.mktmpdir do |dir|
      make_project(dir)
      prefs = { 'TODO Markers' => [
        { 'name' => 'NOTE', 'pattern' => '/note:\s*(.*)$/i', 'color' => '#123456' },
        { 'name' => 'TODO', 'pattern' => '/TODO[\s,:]+(\S.*)$/i', 'disabled' => true },
      ] }
      File.write(File.join(dir, 'notes.txt'), "Note: remember\n")
      out, err, status = run_command('Show TODO List', env: { 'TM_PROJECT_DIRECTORY' => dir }, prefs: prefs)
      assert status.success?, err
      assert_includes out, 'box.innerHTML = "1";'
      assert_includes out, '.bg_NOTE {background-color: #123456;'
      assert_includes out, 'remember'
      refute_includes out, 'jump_to_TODO'
    end
  end

  def test_root_project_directory_is_refused
    out, _, status = run_command('Show TODO List', env: { 'TM_PROJECT_DIRECTORY' => '/' })
    refute status.success?
    assert_includes out, 'Your project directory is the root directory!'
  end

  def test_insert_todo_list
    out, err, status = run_command('Insert TODO List', env: { 'TM_COMMENT_START' => '# ' })
    assert status.success?, err
    assert_equal '# TODO ', out

    out, = run_command('Insert TODO List', env: { 'TM_COMMENT_START' => '// ', 'TM_COMMENT_START_2' => '/*', 'TM_COMMENT_END_2' => '*/' })
    assert_equal "/*\n\tTODO $0\n*/", out
  end

  def test_help
    BundleSupportTest.skip_unless_cmark(self)
    out, err, status = run_command('Help')
    assert status.success?, err
    assert_includes out, %{<a href="javascript:void(0)" onClick="TextMate.system(}
    refute_match(%r{<span[^>]*>[^<]*</a>}, out)
  end

  def test_open_radar_rejects_other_text
    out, err, status = run_command('Open Radar', stdin: 'radar://nope')
    assert status.success?, err
    assert_equal "Error parsing issue number: radar://nope\n", out
  end
end
