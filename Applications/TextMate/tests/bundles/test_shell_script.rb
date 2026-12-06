require_relative 'helper'
require 'fileutils'
require 'tmpdir'

# Shell Script bundle commands, run the way TextMate runs them: the command
# script is written to a file and executed with Bundle Support’s bin (and so
# tmruby) on PATH.
class TestShellScriptBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Shell Script.tmbundle')

  def setup
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, 'bin')
    Dir.mkdir(@bin)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def fake_tool (name, script)
    path = File.join(@bin, name)
    File.write(path, "#!/bin/sh\n#{script}")
    File.chmod(0755, path)
    path
  end

  def run_command (file, stdin: '', env: {})
    item   = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))
    script = File.join(@dir, 'command')
    File.write(script, item['command'])
    File.chmod(0755, script)
    env = {
      'PATH'            => [ @bin, File.join(BundleSupportTest::SUPPORT, 'bin'), ENV['PATH'] ].join(':'),
      'TM_BUNDLED_RUBY' => RbConfig.ruby,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
    }.merge(env)
    Open3.capture3(env, script, stdin_data: stdin, chdir: @dir)
  end

  def test_toggle_backticks
    out, err, status = run_command('Toggle Backticks.plist', stdin: '`ls -l`')
    assert status.success?, err
    assert_equal '$(ls -l)', out
    out, = run_command('Toggle Backticks.plist', stdin: "$(echo\nhi)")
    assert_equal "`echo\nhi`", out
    out, = run_command('Toggle Backticks.plist', stdin: 'plain')
    assert_equal 'plain', out
  end

  def test_validate_syntax_ok
    shellcheck = fake_tool('shellcheck', "cat >/dev/null\n")
    mate = fake_tool('mate', "echo \"$@\" >>'#{@dir}/mate.log'\n")
    out, err, status = run_command('Validate Syntax.tmCommand', stdin: "echo hi\n", env: { 'TM_SHELLCHECK' => shellcheck, 'TM_MATE' => mate })
    assert status.success?, err
    assert_equal "OK\n", out
    assert_equal "--clear-mark warning\n", File.read(File.join(@dir, 'mate.log'))
  end

  def test_validate_syntax_marks_warnings
    shellcheck = fake_tool('shellcheck', <<~SH)
      cat >/dev/null
      echo "-:2:6: warning: Quote this to prevent word splitting. [SC2046]"
      echo "-:3:1: note: Don't use ls. [SC2012]"
    SH
    mate = fake_tool('mate', "for a in \"$@\"; do printf '[%s]' \"$a\"; done >>'#{@dir}/mate.log'; echo >>'#{@dir}/mate.log'\n")
    out, err, status = run_command('Validate Syntax.tmCommand', stdin: "x\n", env: { 'TM_SHELLCHECK' => shellcheck, 'TM_MATE' => mate })
    assert status.success?, err
    assert_match(/SC2046/, out)
    log = File.read(File.join(@dir, 'mate.log')).lines(chomp: true)
    assert_equal '[--clear-mark][warning]', log[0]
    assert_equal '[--line][2:6]', log[1]
    assert_equal "[--line][2:6][--set-mark][warning: warning: Quote this to prevent word splitting. [SC2046]]", log[2]
    assert_equal "[--line][3:1][--set-mark][warning: note: Don't use ls. [SC2012]]", log[3]
  end

  def test_open_terminal
    project = File.join(@dir, 'my project')
    Dir.mkdir(project)
    File.write(File.join(project, 'a.sh'), '')
    fake_tool('ps', "printf 'UCOMM\\nlaunchd\\niTerm2\\n'\n")
    fake_tool('osascript', "cat >'#{@dir}/script.applescript'\n")
    _out, err, status = run_command('Open directory in Terminal.plist', env: { 'TM_FILEPATH' => File.join(project, 'a.sh'), 'TM_SELECTED_FILE' => nil, 'TM_TERMINAL' => nil })
    assert status.success?, err
    assert_empty err
    script = File.read(File.join(@dir, 'script.applescript'))
    assert_match(/tell application "iTerm2"/, script)
    assert_includes script, %{write text "cd #{project.gsub(' ', '\\\\\\\\ ')}; clear; pwd"}
  end

  def test_open_terminal_uses_terminal_app
    fake_tool('ps', "printf 'UCOMM\\nlaunchd\\n'\n")
    fake_tool('osascript', "cat >'#{@dir}/script.applescript'\n")
    _out, err, status = run_command('Open directory in Terminal.plist', env: { 'TM_DIRECTORY' => @dir, 'TM_FILEPATH' => nil, 'TM_SELECTED_FILE' => nil, 'TM_TERMINAL' => nil, 'TM_TERMINAL_USE_TABS' => nil })
    assert status.success?, err
    assert_match(/tell application "Terminal"/, File.read(File.join(@dir, 'script.applescript')))
  end
end
