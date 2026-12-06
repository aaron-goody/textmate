require_relative 'helper'
require 'tmpdir'
require 'fileutils'

# Runs the Python bundle’s Ruby-based commands the way TextMate does: the
# command text as an executable script, Bundle Support’s bin on PATH,
# TM_BUNDLED_RUBY set. The Python code they run is the user's (TM_PYTHON).
class TestPythonBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Python.tmbundle')

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @mate = File.join(@dir, 'mate')
    File.write(@mate, "#!/bin/sh\n")
    File.chmod(0755, @mate)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def env (extra = {})
    {
      'PATH'              => "#{File.join(BundleSupportTest::SUPPORT, 'bin')}:#{ENV['PATH']}",
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      'TM_MATE'           => @mate,
      'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle/Support/web-themes'),
      'HOME'              => @dir,
    }.merge(extra)
  end

  def command (file)
    OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))['command']
  end

  def run_command (file, extra_env = {})
    script = File.join(@dir, 'command')
    File.write(script, command(file))
    File.chmod(0755, script)
    Open3.capture3(env(extra_env), script, chdir: @dir)
  end

  def python
    @python ||= %w[ python3 python ].find { |py| system(py, '-c', '', out: File::NULL, err: File::NULL) }
  end

  def run_script (name, source)
    path = File.join(@dir, name)
    File.write(path, source)
    run_command('Run Script.plist', 'TM_FILEPATH' => path, 'TM_FILENAME' => name, 'TM_DISPLAYNAME' => name,
      'TM_DIRECTORY' => @dir, 'TM_PYTHON' => python)
  end

  def test_run_script
    skip 'no python available' unless python
    out, err, status = run_script('hello.py', "import sys\nprint('hello ' + sys.argv[0])\n")
    assert status.success?, err
    assert_match(/Running “hello.py”/, out)
    assert_match(%r{hello #{Regexp.escape(@dir)}/hello.py}, out)
    assert_match(/Program exited with code #0/, out)
  end

  def test_run_unittest_script
    skip 'no python available' unless python
    out, err, status = run_script('test_thing.py', <<~PY)
      import unittest
      class T(unittest.TestCase):
          def test_ok(self): pass
          def test_bad(self): self.assertEqual(1, 2)
      unittest.main()
    PY
    assert status.success?, err
    assert_match(/<span class="test ok">F<\/span>/, out)
    assert_match(/<div class="test fail">FAILED \(failures=1\)<\/div>/, out)
    assert_match(%r{<a class="near" href="txmt://open\?line=\d+&amp;url=file://#{Regexp.escape(@dir)}/test_thing.py">method test_bad</a> in <strong>test_thing.py</strong>}, out)
  end

  # The shell quoting helper used by “Run Script (Terminal)”.
  def test_terminal_esc
    esc = command('Run Script in Python.plist')[/^esc \(\) \{\n.*?^\}\n/m]
    refute_nil esc
    out, err, status = Open3.capture3(env, 'bash', '-c', "#{esc}\nesc \"$1\"", 'bash', %q{it's a "test" \ ok})
    assert status.success?, err
    # shell-quoted, then escaped for embedding in an AppleScript string
    assert_equal %q{'it'\\\\''s a \"test\" \\\\ ok'}, out
  end

  def test_terminal_commands_parse
    [ 'Run Script in Python.plist', 'Debug Script in Terminal.plist' ].each do |file|
      _, err, status = Open3.capture3('bash', '-n', stdin_data: command(file))
      assert status.success?, "#{file}: #{err}"
    end
  end
end
