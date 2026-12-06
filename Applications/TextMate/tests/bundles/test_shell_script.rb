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

  # =================
  # = Open Terminal =
  # =================

  # Runs Open Terminal with fake ps (listing +processes+) and osascript;
  # returns the AppleScript and the command line it was given.
  def open_terminal (processes, env)
    fake_tool('ps', "[ \"$*\" = '-x -o ucomm=' ] || exit 1\nprintf '%s\\n' #{processes.map { |p| "'#{p}'" }.join(' ')}\n")
    fake_tool('osascript', "cat >'#{@dir}/script.applescript'\nprintf '%s\\n' \"$@\" >'#{@dir}/osascript.args'\n")
    env = { 'TM_SELECTED_FILE' => nil, 'TM_FILEPATH' => nil, 'TM_DIRECTORY' => nil, 'TM_PROJECT_DIRECTORY' => nil,
            'HOME' => @dir, 'TM_TERMINAL' => nil, 'TM_TERMINAL_USE_TABS' => nil }.merge(env)
    _out, err, status = run_command('Open directory in Terminal.plist', env: env)
    assert status.success?, err
    assert_empty err
    args = File.read(File.join(@dir, 'osascript.args')).lines(chomp: true)
    assert_equal '-', args[0]
    [ File.read(File.join(@dir, 'script.applescript')), args[1] ]
  end

  # The directory the command line changes to, in each shell the user may have.
  def assert_changes_to (dir, cmd)
    fake_tool('clear', '')
    %w[ /bin/bash /bin/zsh /bin/sh ].select { |sh| File.executable?(sh) }.each do |sh|
      out, err, status = Open3.capture3({ 'PATH' => "#{@bin}:/usr/bin:/bin" }, sh, '-c', cmd, chdir: '/')
      assert status.success?, "#{sh}: #{err}"
      assert_equal "#{dir}\n", out, sh
    end
  end

  def test_open_terminal
    project = File.join(File.realpath(@dir), %q{my "project" it's $HOME})
    Dir.mkdir(project)
    File.write(File.join(project, 'a.sh'), '')
    script, cmd = open_terminal(%w[ launchd iTerm2 ], 'TM_FILEPATH' => File.join(project, 'a.sh'))
    assert_match(/tell application "iTerm2"/, script)
    refute_match(/terminal|launch session/, script, 'no pre-3.0 iTerm dictionary')
    assert_match(/create window with default profile/, script) # no window: a new one, without an extra tab
    assert_equal "cd '#{project.gsub("'", %q{'\\\\''})}'; clear; pwd", cmd
    assert_changes_to project, cmd
  end

  def test_open_terminal_uses_terminal_app
    script, cmd = open_terminal(%w[ launchd iTerm ], 'TM_DIRECTORY' => @dir)
    assert_match(/tell application "Terminal"/, script)
    assert_equal "cd '#{@dir}'; clear; pwd", cmd
    script, = open_terminal(%w[ iTerm2 ], 'TM_DIRECTORY' => @dir, 'TM_TERMINAL' => 'Terminal')
    assert_match(/tell application "Terminal"/, script, 'TM_TERMINAL wins')
  end

  def test_open_terminal_picks_the_directory
    sub = File.join(@dir, 'sub')
    Dir.mkdir(sub)
    File.write(File.join(@dir, 'file.txt'), '')
    _, cmd = open_terminal([], 'TM_SELECTED_FILE' => sub, 'TM_FILEPATH' => File.join(@dir, 'file.txt'))
    assert_equal "cd '#{sub}'; clear; pwd", cmd # a folder selected in the file browser
    _, cmd = open_terminal([], 'TM_SELECTED_FILE' => File.join(@dir, 'file.txt'), 'TM_FILEPATH' => File.join(sub, 'x'))
    assert_equal "cd '#{@dir}'; clear; pwd", cmd
    _, cmd = open_terminal([], 'TM_FILEPATH' => File.join(@dir, 'gone.txt'), 'TM_PROJECT_DIRECTORY' => sub)
    assert_equal "cd '#{sub}'; clear; pwd", cmd # unsaved: the project
    _, cmd = open_terminal([], {})
    assert_equal "cd '#{@dir}'; clear; pwd", cmd # home
  end

  # ================
  # = Execute Line =
  # ================

  def execute (code, file: 'Execute Line.tmCommand', **env)
    env = { 'TM_BASH' => nil, 'TM_SHELL' => nil, 'SHELL' => nil, 'TM_SCOPE' => 'text.plain', 'TM_DIRECTORY' => @dir, 'BASH_ENV' => nil, 'ENV' => nil }.merge(env.transform_keys(&:to_s))
    out, err, status = run_command(file, stdin: code, env: env)
    assert status.success?, err
    assert_empty err
    out
  end

  def which (shell)
    ENV['PATH'].split(':').push('/bin', '/opt/homebrew/bin', '/usr/local/bin').map { |d| File.join(d, shell) }.find { |p| File.executable?(p) }
  end

  def test_execute_line_uses_login_shell
    zsh = which('zsh') or skip 'zsh not found'
    code = %q{x=abc; print -r -- ${(U)x} "$ZSH_NAME" $PWD:t}
    assert_equal "\nABC zsh #{File.basename(@dir)}\n", execute(code, SHELL: zsh)
    assert_equal "\nABC zsh #{File.basename(@dir)}\n", execute(code), 'without SHELL: zsh'
    assert_equal 'ABC zsh', execute(%q{x=abc; print -r -- ${(U)x} "$ZSH_NAME"}, file: 'Execute Line and Replace With Result.tmCommand', SHELL: zsh)
  end

  def test_execute_line_bash
    bash = which('bash') or skip 'bash not found'
    code = %q{a=(x y); echo "${#a[@]} ${BASH_VERSION:+bash}"; echo 'it'\''s' >&2}
    assert_equal "\n2 bash\nit's\n", execute(code, SHELL: bash)
    assert_equal "\n2 bash\nit's\n", execute(code, SHELL: '/bin/zsh', TM_BASH: bash), 'TM_BASH is still honored'
    assert_equal "\n2 bash\nit's\n", execute(code, SHELL: '/bin/zsh', TM_SHELL: bash)
  end

  def test_execute_line_other_login_shells
    { 'fish' => %q{set -l x abc; echo (string upper $x) $FISH_VERSION | string match -r '^ABC'},
      'tcsh' => %q{set x = aBC; echo $x:u} }.each do |name, code|
      shell = which(name) or next
      assert_equal "\nABC\n", execute(code, SHELL: shell), name
      # A shell script is sh syntax: it does not run in fish or tcsh.
      assert_equal "\nABC\n", execute('x=abc; echo ${x:u}', SHELL: shell, TM_SCOPE: 'source.shell.bash meta.function'), name if which('zsh')
    end
    skip 'neither fish nor tcsh found' unless which('fish') || which('tcsh')
  end

  def test_execute_line_reads_no_stdin_of_its_own
    # The code is passed with -c, so a command reading stdin cannot eat the rest of it.
    assert_equal "\nfirst\nsecond\n", execute("echo first\ncat\necho second\n", SHELL: '/bin/sh')
  end
end
