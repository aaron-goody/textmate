require_relative 'helper'
require 'tmpdir'
require 'fileutils'
require 'socket'
require 'net/http'

# Runs the Python bundle’s commands the way TextMate does: the command text
# as an executable script, Bundle Support’s bin on PATH, TM_BUNDLED_RUBY set.
# Commands that need Python use python3 from the PATH (skipped without it);
# checkers and other tools are faked.
class TestPythonBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Python.tmbundle')

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @bin = File.join(@dir, 'bin')
    Dir.mkdir(@bin)
    @mate = fake_tool('mate', '')
    @servers = []
  end

  def teardown
    @servers.each { |port| system('pkill', '-f', "pydoc_server.py #{port}") }
    FileUtils.rm_rf(@dir)
  end

  def fake_tool (name, body)
    path = File.join(@bin, name)
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0755, path)
    path
  end

  def env (extra = {})
    {
      'PATH'              => "#{@bin}:#{File.join(BundleSupportTest::SUPPORT, 'bin')}:#{ENV['PATH']}",
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      'TM_MATE'           => @mate,
      'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle/Support/web-themes'),
      'HOME'              => @dir,
      'LANG'              => 'en_US.UTF-8',
      'TM_PYTHON'         => nil,
      'TM_PYCHECKER'      => nil,
      'TM_PYCHECKER_OPTIONS' => nil,
      'TM_PROJECT_DIRECTORY' => nil,
      'TM_SELECTED_TEXT'  => nil,
      'PYTHONPATH'        => nil,
    }.merge(extra)
  end

  def command (file)
    OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))['command']
  end

  def run_command (file, extra_env = {}, stdin = '')
    script = File.join(@dir, 'command')
    File.write(script, command(file))
    File.chmod(0755, script)
    Open3.capture3(env(extra_env), script, chdir: @dir, stdin_data: stdin)
  end

  def python
    return @python if defined?(@python)
    @python = %x{command -v python3 2>/dev/null}.chomp
    @python = nil unless !@python.empty? && system(@python, '-c', 'import sys; sys.exit(sys.version_info < (3, 9))', out: File::NULL, err: File::NULL)
    @python
  end

  def free_port
    server = TCPServer.new('127.0.0.1', 0)
    server.addr[1]
  ensure
    server&.close
  end

  # ==============
  # = Run Script =
  # ==============

  def run_script (name, source, extra_env = { 'TM_PYTHON' => python })
    path = File.join(@dir, name)
    File.write(path, source)
    run_command('Run Script.plist', { 'TM_FILEPATH' => path, 'TM_FILENAME' => name, 'TM_DISPLAYNAME' => name,
      'TM_DIRECTORY' => @dir }.merge(extra_env))
  end

  def test_run_script
    skip 'python3 not available' unless python
    out, err, status = run_script('hello.py', "import sys\nprint('hello ' + sys.argv[0])\n")
    assert status.success?, err
    assert_match(/Running “hello.py”/, out)
    assert_match(%r{hello #{Regexp.escape(@dir)}/hello.py}, out)
    assert_match(/Program exited with code #0/, out)
  end

  def test_run_script_exception
    skip 'python3 not available' unless python
    out, err, status = run_script('boom.py', "def f():\n    raise ValueError('bad <x>')\nf()\n")
    assert status.success?, err
    assert_includes out, "<p id='exception'><strong>ValueError:</strong> &#x27;bad &lt;x&gt;&#x27;</p>"
    assert_includes out, "<a class='near' href='txmt://open?line=2&url=file://#{@dir}/boom.py'>function f</a> in <strong>boom.py</strong> at line 2"

    out, err, status = run_script('syntax.py', "x = (1,\n  2\nprint(x)\n")
    assert status.success?, err
    assert_match(%r{<strong>SyntaxError:</strong>}, out)
    assert_match(%r{<a class='near' href='txmt://open\?line=\d+&column=\d+&url=file://#{Regexp.escape(@dir)}/syntax.py'>line \d+, column \d+</a>}, out)
  end

  # Without TM_PYTHON or a #! line, Run Script uses python3 from the PATH.
  def test_run_script_defaults_to_python3
    fake_tool('python3', 'echo "fake python3 $*"')
    fake_tool('python', 'echo "python 2 must not be used"; exit 1')
    out, err, status = run_script('plain.py', "print('x')\n", {})
    assert status.success?, err
    assert_includes out, "fake python3 -u #{@dir}/plain.py"

    # the #! line comes before python3
    fake_tool('mypython', 'echo "my python $*"')
    out, err, status = run_script('bang.py', "#!#{@bin}/mypython\nprint('x')\n", {})
    assert status.success?, err
    assert_includes out, "my python"
    refute_includes out, "fake python3"
  end

  # The exception hook (sitecustomize.py) is run from a copy, so that Python
  # does not write bytecode caches into the app bundle.
  def test_run_script_hook_copy
    fake_tool('python3', 'echo "PYTHONPATH=$PYTHONPATH"')
    out, err, status = run_script('plain.py', "print('x')\n", 'TMPDIR' => @dir, 'PYTHONPATH' => '/my/lib')
    assert status.success?, err
    hook_dir = File.join(@dir, 'TextMate-Python')
    assert_includes out, "PYTHONPATH=#{hook_dir}:/my/lib"
    assert_equal File.read(File.join(BUNDLE, 'Support', 'sitecustomize.py')), File.read(File.join(hook_dir, 'sitecustomize.py'))
  end

  def test_run_unittest_script
    skip 'python3 not available' unless python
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

  def test_run_project_unittests
    skip 'python3 not available' unless python
    File.write(File.join(@dir, 'fooTest.py'), "print('ran foo <test>')\n")
    out, err, status = run_command('Run Project Unittests.plist', 'TM_PYTHON' => python)
    assert status.success?, err
    assert_includes out, 'ran foo &lt;test&gt;'
  end

  # ============
  # = Terminal =
  # ============

  # Runs a Terminal command with fake osascript and ps (listing `processes`);
  # returns the AppleScript osascript got on stdin and its arguments.
  def run_in_terminal (file, processes, extra_env = {}, stdin = '')
    fake_tool('ps', "[ \"$*\" = '-x -o ucomm=' ] || exit 1\nprintf '%s\\n' #{processes.map { |p| "'#{p}'" }.join(' ')}")
    fake_tool('osascript', "cat >'#{@dir}/script.applescript'\nprintf '%s\\n' \"$@\" >'#{@dir}/osascript.args'")
    _, err, status = run_command(file, { 'TM_TERMINAL' => nil, 'TM_TERMINAL_USE_TABS' => nil }.merge(extra_env), stdin)
    assert status.success?, err
    assert_empty err
    [ File.read(File.join(@dir, 'script.applescript')), File.read(File.join(@dir, 'osascript.args')).lines(chomp: true) ]
  end

  def assert_compiles (applescript)
    return unless File.executable?('/usr/bin/osacompile')
    path = File.join(@dir, 'compile.applescript')
    File.write(path, applescript)
    out, status = Open3.capture2e('/usr/bin/osacompile', '-o', File.join(@dir, 'compiled.scpt'), path)
    assert status.success?, out
  end

  def sq (str)
    "'" + str.gsub("'", %q{'\\\\''}) + "'"
  end

  # The command line must survive the user’s shell in the terminal.
  def assert_runs_in_shells (cmd, expected)
    fake_tool('clear', '')
    %w[ /bin/bash /bin/zsh /bin/sh ].select { |sh| File.executable?(sh) }.each do |sh|
      out, err, status = Open3.capture3(env, sh, '-c', cmd, chdir: '/')
      assert status.success?, "#{sh}: #{err}"
      assert_equal expected, out, sh
    end
  end

  def test_run_script_in_terminal
    dir = File.join(@dir, %q{it's "a" $dir})
    Dir.mkdir(dir)
    path = File.join(dir, 'x.py')
    py = fake_tool('fake python', %q{printf '%s|' "$PWD" "$@"})
    script, args = run_in_terminal('Run Script in Python.plist', %w[ Finder iTerm ], { 'TM_FILEPATH' => path, 'TM_DIRECTORY' => dir, 'TM_PYTHON' => py }, "print(1)\n")
    assert_equal "print(1)\n", File.read(path)
    assert_match(/tell application "Terminal"/, script)
    assert_compiles script
    assert_equal [ '-', "clear; cd #{sq(dir)}; #{sq(py)} #{sq(path)}" ], args
    assert_runs_in_shells args[1], "#{dir}|#{path}|"

    script, args = run_in_terminal('Run Script in Python.plist', %w[ Finder iTerm2 ], { 'TM_FILEPATH' => nil, 'TM_DIRECTORY' => nil, 'TMPDIR' => @dir }, "print(1)\n")
    assert_match(/tell application "iTerm2"/, script)
    refute_match(/terminal|launch session/, script, 'no pre-3.0 iTerm dictionary')
    assert_compiles script if Dir.exist?('/Applications/iTerm.app')
    assert_match(%r{\Aclear; 'python3' '(/.+/pythonInTerm\.\w+)'; rm -f '\1'\z}, args[1])

    script, = run_in_terminal('Run Script in Python.plist', %w[ iTerm2 ], { 'TM_FILEPATH' => path, 'TM_TERMINAL' => 'Terminal' })
    assert_match(/tell application "Terminal"/, script, 'TM_TERMINAL wins')
    script, = run_in_terminal('Run Script in Python.plist', [], { 'TM_FILEPATH' => path, 'TM_TERMINAL' => 'iTerm' })
    assert_match(/tell application "iTerm2"/, script)
  end

  def test_debug_script_in_terminal
    script, args = run_in_terminal('Debug Script in Terminal.plist', [], 'TM_FILEPATH' => "/tmp/it's.py", 'TM_PYTHON' => '/opt/py thon')
    assert_match(/tell application "Terminal"/, script)
    assert_compiles script
    assert_equal [ '-', %q{'/opt/py thon' -m pdb '/tmp/it'\''s.py'} ], args
  end

  # ==================
  # = Validate Syntax =
  # ==================

  def check_syntax (source, extra_env = {})
    path = File.join(@dir, 'checked.py')
    File.write(path, source)
    run_command('Check Python Syntax.plist', { 'TM_FILEPATH' => path, 'TM_PYTHON' => python }.merge(extra_env))
  end

  def test_check_syntax_builtin
    skip 'python3 not available' unless python
    out, err, status = check_syntax("import os\nprint(os.sep)\n", 'TM_PYCHECKER' => 'builtin')
    assert status.success?, err
    assert_includes out, 'PyCheckMate 2.0 &ndash; Syntax check only'
    assert_match(%r{Syntax Errors\.\.\.<br><br>\s*None<br>}, out)
    refute_includes out, 'Please install' # the user chose the built-in check

    out, err, status = check_syntax("def f(:\n    pass\n", 'TM_PYCHECKER' => 'builtin')
    assert status.success?, err
    assert_match(%r{<a href="txmt://open\?url=file://#{Regexp.escape(@dir)}/checked.py&line=1&column=\d+">checked.py:1</a> invalid syntax}, out)
  end

  def test_check_syntax_fake_checker
    skip 'python3 not available' unless python
    checker = fake_tool('flake8', <<~SH)
      if [ "$1" = --version ]; then echo "7.1.1 (mccabe: 0.7.0, pycodestyle: 2.12.1, pyflakes: 3.2.0) CPython 3.9.6 on Darwin"; exit 0; fi
      echo "args: $*" >&2
      for f; do :; done
      echo "$f:1:1: F401 'os' imported but unused <x>"
      echo "$f:3: E999 no column"
      echo "some other line"
      exit 1
    SH
    out, err, status = check_syntax("import os\n", 'TM_PYCHECKER' => checker, 'TM_PYCHECKER_OPTIONS' => "--max-line-length=100 '--select=E,F'",
      'TM_PROJECT_DIRECTORY' => @dir)
    assert status.success?, err
    assert_includes out, 'PyCheckMate 2.0 &ndash; flake8 7.1.1'
    assert_includes out, "<title>PyCheckMate checked.py &mdash; #{File.basename(@dir)}</title>"
    assert_includes out, %{<a href="txmt://open?url=file://#{@dir}/checked.py&line=1&column=1">checked.py:1</a> F401 &#x27;os&#x27; imported but unused &lt;x&gt;<br>}
    assert_includes out, %{<a href="txmt://open?url=file://#{@dir}/checked.py&line=3">checked.py:3</a> E999 no column<br>}
    assert_includes out, 'some other line<br>'
    assert_includes out, %{<span class="stderr">args: --max-line-length=100 --select=E,F #{@dir}/checked.py</span><br>}
    assert_includes out, 'Exit status: 1'
  end

  def test_check_syntax_checker_order
    skip 'python3 not available' unless python
    pybin = File.dirname(File.realpath(python))
    found = %w[ ruff flake8 pyflakes pycodestyle pylint ].select { |c| File.executable?(File.join(pybin, c)) || File.executable?(File.join(File.dirname(python), c)) }
    skip "checkers installed next to python3: #{found.join(', ')}" unless found.empty?
    fake_tool('pylint', 'if [ "$1" = --version ]; then echo "pylint 3.3.1"; echo "astroid 3.3.5"; exit 0; fi; echo "pylint ran $*"')
    fake_tool('ruff', 'if [ "$1" = --version ]; then echo "ruff 0.6.9"; exit 0; fi; echo "ruff ran $*"')
    out, err, status = check_syntax("x = 1\n")
    assert status.success?, err
    assert_includes out, 'PyCheckMate 2.0 &ndash; Ruff 0.6.9'
    assert_includes out, "ruff ran check --no-cache --output-format=concise #{@dir}/checked.py"

    out, err, status = check_syntax("x = 1\n", 'TM_PYCHECKER' => 'pylint')
    assert status.success?, err
    assert_includes out, 'PyCheckMate 2.0 &ndash; Pylint 3.3.1'
    assert_includes out, 'pylint ran --msg-template={path}:{line}:{column}: {msg_id} {msg} ({symbol}) --score=n'
  end

  def test_check_syntax_no_checker
    skip 'python3 not available' unless python
    # an unknown TM_PYCHECKER and no checkers on a minimal PATH
    out, err, status = check_syntax("x = 1\n", 'TM_PYCHECKER' => 'no-such-checker', 'PATH' => "#{@bin}:/usr/bin:/bin")
    skip 'a checker is installed next to python3' if out.include?('Exit status')
    assert status.success?, err
    assert_includes out, 'Syntax check only'
    assert_includes out, 'Please install <a href'
    assert_includes out, ">Ruff</a>, "
    assert_includes out, " or <a href=\"javascript:TextMate.system('open https://pylint.readthedocs.io/', null)\">Pylint</a>"
  end

  # Real checkers, if installed: the expected message, as line and (1-based) column.
  { 'ruff' => [ 5, 12 ], 'flake8' => [ 5, 12 ], 'pyflakes' => [ 5, 12 ], 'pycodestyle' => [ 4, 7 ], 'pylint' => [ 5, 12 ] }.each do |checker, (line, column)|
    define_method("test_check_syntax_with_#{checker}") do
      skip 'python3 not available' unless python
      path = %x{command -v #{checker} 2>/dev/null}.chomp
      skip "#{checker} not installed" if path.empty?
      out, err, status = check_syntax("import os\n\n\ndef f( x ):\n    return y\n", 'TM_PYCHECKER' => path)
      assert status.success?, err
      assert_match(/PyCheckMate 2\.0 &ndash; \S+ \d/, out)
      assert_includes out, %{<a href="txmt://open?url=file://#{@dir}/checked.py&line=#{line}&column=#{column}">checked.py:#{line}</a>}
    end
  end

  # ===========
  # = Symbols =
  # ===========

  SYMBOLS = <<~PY
    import os

    class Outer:
        def method(self):
            pass

        class Inner(object):
    \tdef deep(self): # tab = 8 columns
                x = 1

    async def coro():
        pass
  PY

  def test_show_symbol
    { 1 => '', 3 => 'Outer', 5 => 'Outer.method', 7 => 'Outer.Inner', 9 => 'Outer.Inner.deep', 12 => 'coro' }.each do |line, symbol|
      out, err, status = run_command('Show Symbol.tmCommand', { 'TM_LINE_NUMBER' => line.to_s }, SYMBOLS)
      assert status.success?, err
      assert_equal "#{symbol}\n", out, "line #{line}"
    end
  end

  def test_copy_symbol
    copied = File.join(@dir, 'copied')
    fake_tool('pbcopy', "cat > '#{copied}'")
    _, err, status = run_command('Copy Symbol.tmCommand', { 'TM_LINE_NUMBER' => '9' }, SYMBOLS)
    assert status.success?, err
    assert_equal 'Outer.Inner.deep', File.read(copied)
  end

  # =================
  # = Code snippets =
  # =================

  # macOS has no `python`, only python3.
  def test_shebangs_use_python3
    snippets = Dir.glob(File.join(BUNDLE, 'Snippets', '*')).map { |path| OSX::PropertyList.load(File.binread(path)) }
    assert_equal "#!/usr/bin/env python3\n", snippets.find { |s| s['tabTrigger'] == 'py' }['content']
    Dir.glob(File.join(BUNDLE, '{Snippets,Templates,Commands}', '**', '*')).each do |path|
      next if File.directory?(path)
      refute_match(%r{#!\s*(?:/usr/bin/env\s+|\S*/)python(?![\w.])}, File.read(path), path)
    end
  end

  def test_new_function
    out, err, status = run_command('New Function.plist', 'TM_CURRENT_WORD' => 'frobnicate')
    assert status.success?, err
    assert_equal "def frobnicate(${3:self${2/([^,])?.*/(?1:, )/}${2:arg}}):\n\t${4/.+/\"\"\"/}${4:docstring for frobnicate}${4/.+/\"\"\"\n/}${4/.+/\t/}${0:pass}\n", out

    out, _, _ = run_command('New Function.plist', 'TM_CURRENT_WORD' => 'eq')
    assert out.start_with?("def __eq__(self, other):\n\t${4/.+/\"\"\"/}${4:docstring for __eq__}"), out
    out, _, _ = run_command('New Function.plist', 'TM_CURRENT_WORD' => 'setitem')
    assert out.start_with?("def __setitem__(self, key, value):\n"), out
    out, _, _ = run_command('New Function.plist', 'TM_CURRENT_WORD' => 'init')
    assert out.start_with?("def __init__(self${2/([^,])?.*/(?1:, )/}${2:arg}):\n"), out

    out, _, status = run_command('New Function.plist')
    assert_equal 206, status.exitstatus
    assert_includes out, 'Please type the new function'
  end

  def test_super
    skip 'python3 not available' unless python
    # (the tab trigger has been removed: lines 4 and 7 are indented but empty)
    doc = "class A(Base):\n" \
          "    def method(self, a, b=1, *args, c, **kw):\n" \
          "        x = 1\n" \
          "        \n" \
          "    @staticmethod\n" \
          "    def static(a):\n" \
          "        \n"
    out, err, status = run_command('super.tmCommand', { 'TM_PYTHON' => python, 'TM_LINE_NUMBER' => '4', 'TM_LINE_INDEX' => '8' }, doc)
    assert status.success?, err
    assert_equal 'super().${1:method}(${2:a}, ${3:b}, ${4:*args}, ${5:c=c}, ${6:**kw})', out

    out, err, status = run_command('super.tmCommand', { 'TM_PYTHON' => python, 'TM_LINE_NUMBER' => '7', 'TM_LINE_INDEX' => '8' }, doc)
    assert status.success?, err
    assert_equal 'super().${1:static}(${2:a})', out

    # outside a class, or unparsable code
    [ "x = 1\n", "def f(:\n" ].each do |src|
      out, err, status = run_command('super.tmCommand', { 'TM_PYTHON' => python, 'TM_LINE_NUMBER' => '1', 'TM_LINE_INDEX' => '0' }, src)
      assert status.success?, err
      assert_equal 'super().${1:function_name}()', out
    end
  end

  def test_execute_line
    skip 'python3 not available' unless python
    out, err, status = run_command('Execute Line:Selection as Python.tmCommand', { 'TM_PYTHON' => python }, "[x * 2 for x in range(3)]")
    assert status.success?, err
    assert_equal "\n[0, 2, 4]", out

    out, err, status = run_command('Execute Line:Selection as Python.tmCommand', { 'TM_PYTHON' => python, 'TM_SELECTED_TEXT' => '"é" * 2' }, '"é" * 2')
    assert status.success?, err
    assert_equal " #=> 'éé'", out

    out, _, status = run_command('Execute Line:Selection as Python.tmCommand', { 'TM_PYTHON' => python }, 'import os')
    assert_equal 206, status.exitstatus
    assert_equal 'error evaluating: ‘import os’', out
  end

  # =================
  # = Documentation =
  # =================

  def test_documentation_for_module
    skip 'python3 not available' unless python
    out, err, status = run_command('Documentation for Module.plist', 'TM_PYTHON' => python, 'TM_CURRENT_WORD' => 'json')
    assert status.success?, err
    assert_match(/<title>Python: (module|package) json<\/title>/, out)

    out, err, status = run_command('Documentation for Module.plist', 'TM_PYTHON' => python, 'TM_CURRENT_WORD' => 'no_such_module_x')
    assert status.success?, err
    assert_includes out, 'No documentation found for:<pre>no_such_module_x</pre>'
  end

  def test_documentation_for_current_word
    skip 'python3 not available' unless python
    port = free_port
    @servers << port
    doc_env = { 'TM_PYTHON' => python, 'TM_PYDOC_PORT' => port.to_s, 'TM_PYTHONDOCS' => 'https://docs.example/py/',
      'TM_CURRENT_WORD' => 'dumps', 'TM_CURRENT_LINE' => 'x = json.dumps(1)', 'TM_LINE_INDEX' => '12' }
    out, err, status = run_command('Documentation for Current Word.tmCommand', doc_env, "import json\nx = json.dumps(1)\n")
    assert status.success?, err
    assert_includes out, '<h3>Python Library Documentation</h3>'
    assert_includes out, '<li><a href="https://docs.example/py/library/json.html#json.dumps" accesskey="a">json.dumps</a></li>'
    assert_includes out, '<li><a href="https://docs.example/py/library/json.html" accesskey="b">module json</a></li>'
    assert_includes out, '<li><a href="https://docs.example/py/search.html?q=json.dumps" accesskey="c">search for “json.dumps”</a></li>'
    assert_includes out, %{<li><a href="http://localhost:#{port}/json.dumps.html" accesskey="1">function dumps</a></li>}
    # the pydoc server is running
    page = Net::HTTP.get(URI("http://localhost:#{port}/json.dumps.html")) rescue nil
    assert_match(/Pydoc: function dumps/, page.to_s)

    # built-ins
    out, err, status = run_command('Documentation for Current Word.tmCommand', doc_env.merge('TM_SELECTED_TEXT' => 'ValueError'), "\n")
    assert status.success?, err
    assert_includes out, 'href="https://docs.example/py/library/exceptions.html#ValueError"'

    # unknown words: only a search link
    out, err, status = run_command('Documentation for Current Word.tmCommand', doc_env.merge('TM_SELECTED_TEXT' => 'nosuchthing_zz'), "\n")
    assert status.success?, err
    assert_includes out, 'href="https://docs.example/py/search.html?q=nosuchthing_zz"'
    refute_includes out, 'Pydoc Documentation'
  end

  def test_documentation_in_browser
    skip 'python3 not available' unless python
    port = free_port
    @servers << port
    opened = File.join(@dir, 'opened')
    fake_tool('open', "echo \"$@\" > '#{opened}'")
    out, err, status = run_command('Documentation in Browser.plist', 'TM_PYTHON' => python, 'TM_PYDOC_PORT' => port.to_s)
    assert status.success?, err
    assert_includes out, '<h2>Pydoc Server</h2>'
    assert_includes out, %{<a href="http://localhost:#{port}/">}
    assert_equal "http://localhost:#{port}/\n", File.read(opened)
  end

  # =================================================
  # = Bundle Support’s Python helpers (lib/*.py)    =
  # =================================================

  def test_bundle_support_python_helpers
    skip 'python3 not available' unless python
    dialog = fake_tool('dialog', "cat > '#{@dir}/dialog_in'; printf '<plist version=\"1.0\"><dict><key>selectedIndex</key><integer>2</integer></dict></plist>'")
    code = <<~PY
      import tm_helpers, dialog
      print(tm_helpers.from_plist(tm_helpers.to_plist({'a': ['é', 1]})))
      print(tm_helpers.current_word(r'[A-Za-z_.]*'))
      print(tm_helpers.env_python())
      print(tm_helpers.sh_escape("it's é"))
      print(dialog.menu([('One', 1), None, ('Two', 2)]))
    PY
    out, err, status = Open3.capture3(env('PYTHONPATH' => File.join(BundleSupportTest::SUPPORT, 'lib'), 'DIALOG' => dialog,
      'TM_PYTHON' => python, 'TM_CURRENT_WORD' => 'path', 'TM_CURRENT_LINE' => 'x = os.path.join', 'TM_LINE_INDEX' => '9'),
      python, '-c', code)
    assert status.success?, err
    version = %x{#{python} -c 'import sys; print("%d%d" % sys.version_info[:2])'}.chomp
    assert_equal "{'a': ['é', 1]}\nos.path.join\n('#{python}', #{version})\nit\\'s\\ é\n2\n", out
    assert_includes File.read(File.join(@dir, 'dialog_in')), '<string>Two</string>'
  end
end

