require_relative 'helper'
require 'fileutils'
require 'tmpdir'

# bin/tm_run_in_terminal picks iTerm2 or Terminal and hands the command line
# to osascript. osascript and ps are faked: the AppleScript and its
# arguments are recorded, and compiled with osacompile when available.
class TestRunInTerminal < Minitest::Test
  TOOL = File.join(BundleSupportTest::SUPPORT, 'bin', 'tm_run_in_terminal')

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @bin = File.join(@dir, 'bin')
    Dir.mkdir(@bin)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def fake_tool (name, body)
    path = File.join(@bin, name)
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0755, path)
  end

  # Runs the tool with ps listing +processes+; returns the AppleScript and
  # the arguments osascript got.
  def run_tool (processes, env = {}, args: [ 'echo hi' ])
    fake_tool('ps', "[ \"$*\" = '-x -o ucomm=' ] || exit 1\nprintf '%s\\n' #{processes.map { |p| "'#{p}'" }.join(' ')}")
    fake_tool('osascript', "cat >'#{@dir}/script.applescript'\nprintf '%s\\n' \"$@\" >'#{@dir}/osascript.args'")
    env = { 'PATH' => "#{@bin}:/usr/bin:/bin", 'TM_TERMINAL' => nil, 'TM_TERMINAL_USE_TABS' => nil }.merge(env)
    out, err, status = Open3.capture3(env, [ TOOL, TOOL ], *args) # array form: the path has spaces
    assert status.success?, err
    assert_empty out + err
    [ File.read(File.join(@dir, 'script.applescript')), File.read(File.join(@dir, 'osascript.args')).lines(chomp: true) ]
  end

  def assert_compiles (applescript)
    return unless File.executable?('/usr/bin/osacompile')
    path = File.join(@dir, 'compile.applescript')
    File.write(path, applescript)
    out, status = Open3.capture2e('/usr/bin/osacompile', '-o', File.join(@dir, 'compiled.scpt'), path)
    assert status.success?, out
  end

  def test_terminal_when_iterm2_is_not_running
    cmd = %q{cd '/tmp/it'\''s "here"'; clear; pwd}
    script, args = run_tool(%w[ launchd Finder iTerm ], {}, args: [ cmd ])
    assert_match(/tell application "Terminal"/, script)
    assert_match(/do script \(item 1 of argv\)/, script)
    refute_match(/System Events|iTerm/, script)
    assert_equal [ '-', cmd ], args # passed through untouched
    assert_compiles script
  end

  def test_iterm2_when_running
    script, args = run_tool(%w[ launchd iTerm2 ])
    assert_match(/tell application "iTerm2"/, script)
    refute_match(/terminal|launch session/, script, 'no pre-3.0 iTerm dictionary')
    # a tab in the front window, a new window (and no extra tab) if there is none
    assert_match(/if exists the first window then\s+tell the first window to set newTab to \(create tab with default profile\)\s+else\s+set newTab to current tab of \(create window with default profile\)/, script)
    assert_match(/write text \(item 1 of argv\)/, script)
    assert_equal [ '-', 'echo hi' ], args
    assert_compiles script if Dir.exist?('/Applications/iTerm.app')
  end

  def test_tm_terminal_wins
    script, = run_tool(%w[ iTerm2 ], { 'TM_TERMINAL' => 'Terminal' })
    assert_match(/tell application "Terminal"/, script)
    %w[ iTerm iterm2 ITERM ].each do |name|
      script, = run_tool([], { 'TM_TERMINAL' => name })
      assert_match(/tell application "iTerm2"/, script, name)
    end
  end

  def test_terminal_tabs
    script, args = run_tool([], { 'TM_TERMINAL_USE_TABS' => '1' })
    assert_match(/keystroke "t" using command down/, script)
    assert_match(/do script \(item 1 of argv\) in the selected tab of the front window/, script)
    assert_equal [ '-', 'echo hi' ], args
    assert_compiles script
    script, = run_tool(%w[ iTerm2 ], { 'TM_TERMINAL_USE_TABS' => '1' })
    assert_match(/tell application "iTerm2"/, script)
  end

  def test_usage
    [ [], [ 'a', 'b' ] ].each do |args|
      _, err, status = Open3.capture3({ 'PATH' => "#{@bin}:/usr/bin:/bin" }, [ TOOL, TOOL ], *args)
      assert_equal 64, status.exitstatus
      assert_match(/usage:/, err)
    end
  end
end
