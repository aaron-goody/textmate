require_relative 'helper'
require 'fileutils'
require 'tmpdir'

# Ruby bundle commands, run the way TextMate runs them: the command script is
# written to a file and executed with Bundle Support’s bin (and so tmruby) on
# PATH. Commands that run the user’s Ruby get TM_RUBY = the running Ruby.
class TestRubyBundle < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'Ruby.tmbundle')
  SUPPORT = File.join(BUNDLE, 'Support')
  CURSOR  = "\u{FFFC}"

  def setup
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, 'bin')
    Dir.mkdir(@bin)
    @mate = logging_tool('mate')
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

  # Logs its arguments, one per line, to «dir»/«name».log.
  def logging_tool (name)
    fake_tool(name, "printf '%s\\n' \"$@\" >>'#{@dir}/#{name}.log'\n")
  end

  def log (name)
    File.read(File.join(@dir, "#{name}.log")).lines(chomp: true)
  end

  def env (extra = {})
    {
      'PATH'              => [ @bin, File.join(BundleSupportTest::SUPPORT, 'bin'), ENV['PATH'] ].join(':'),
      'HOME'              => @dir,
      'LANG'              => 'en_US.UTF-8',
      'LC_CTYPE'          => 'en_US.UTF-8',
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_RUBY'           => RbConfig.ruby,
      'TM_MATE'           => @mate,
      'TM_BUNDLE_SUPPORT' => SUPPORT,
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BASH_INIT'      => File.join(@dir, 'none'),
      'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
      'RUBYLIB'           => nil,
      'RUBYOPT'           => nil,
      'TM_FILEPATH'       => nil,
      'TM_SELECTED_TEXT'  => nil,
      'TM_CURRENT_WORD'   => nil,
      'TM_PROJECT_DIRECTORY' => nil,
    }.merge(extra)
  end

  def item (file)
    OSX::PropertyList.load(File.binread(File.join(BUNDLE, file)))
  end

  def run_code (code, stdin: '', env: {})
    script = File.join(@dir, 'command')
    # TextMate runs commands without a shebang with bash and bash_init.sh.
    code = "#!/bin/bash\n. \"$TM_SUPPORT_PATH/lib/bash_init.sh\"\n#{code}" unless code.start_with?('#!')
    File.write(script, code)
    File.chmod(0755, script)
    Open3.capture3(env(env), script, stdin_data: stdin, chdir: @dir)
  end

  def run_item (file, key: 'command', **opts)
    data = item(file)
    data = data['settings'] if key != 'command'
    run_code(data[key], **opts)
  end

  # Runs a command that must succeed silently on stderr; returns stdout.
  def output_of (file, **opts)
    out, err, status = run_item(file, **opts)
    assert status.success?, "#{file} failed (#{status.exitstatus}):\n#{err}"
    assert_empty err, file
    out
  end

  # ====================
  # = Text transforms  =
  # ====================

  def test_toggle_quote_style
    cmd = 'Commands/Toggle Quote Style.plist'
    assert_equal %q{'it\'s'}, output_of(cmd, stdin: %q{"it's"})
    assert_equal %q(%Q{a\}b}), output_of(cmd, stdin: %q('a}b'))
    assert_equal %q{"say \"hi\""}, output_of(cmd, stdin: %q{%Q{say "hi"}})
    assert_equal %q{%x{ls}}, output_of(cmd, stdin: '`ls`')
  end

  def test_toggle_string_symbol
    cmd = 'Commands/Toggle String:Symbol.tmCommand'
    assert_equal ":foo\n", output_of(cmd, stdin: "\"foo\"\n")
    assert_equal '"bar"', output_of(cmd, stdin: ':bar')
    assert_equal '"x y"', output_of(cmd, stdin: '"x y"')
  end

  def test_toggle_hash_syntax
    cmd = 'Commands/Convert Ruby hash to 1_9 syntax.tmCommand'
    assert_equal "{ a: 1, b: 'x' }\n", output_of(cmd, stdin: "{ :a => 1, :b => 'x' }\n")
    assert_equal "{ :a =>1, :b => \"x, y\" }\n", output_of(cmd, stdin: "{ a:1, b: \"x, y\" }\n")
    # Lines with “=>” but no symbol keys are kept as they are.
    assert_equal "{ 'a' => 1 }\nfoo\n", output_of(cmd, stdin: "{ 'a' => 1 }\nfoo\n")
  end

  def test_rdoc_enclose_and_omit
    assert_equal '*word*$0', output_of('Commands/Enclose in * (RDoc comments).tmCommand', stdin: 'word')
    assert_equal '_$1_$0', output_of('Commands/Enclose in _ (RDoc comments).tmCommand', stdin: '')
    assert_equal '<tt>two words</tt>', output_of('Commands/Enclose in + (RDoc comments).tmCommand', stdin: 'two words')
    assert_equal "\#--\n\# $0\n\#++\n", output_of('Commands/Omit from RDoc.tmCommand', stdin: '')
  end

  def test_memoized_ivar
    doc = "class A\n  def items\n    \n  end\nend\n"
    assert_equal '@${1:items} ${2:||}= ${3:$1}', output_of('Commands/@variable ¦¦= memoized.tmCommand', stdin: doc, env: { 'TM_LINE_NUMBER' => '3' })
    doc = "def initialize\n  \nend\n"
    assert_equal '@${1:initialize} = ${3:$1}'.sub('initialize', 'instance_variable'), output_of('Commands/@variable ¦¦= memoized.tmCommand', stdin: doc, env: { 'TM_LINE_NUMBER' => '2' })
  end

  def test_new_method
    out = output_of('Commands/New Method.plist', stdin: 'foo', env: { 'TM_SELECTED_TEXT' => 'foo' })
    assert_equal "def foo${1/.+/(/}${1:args}${1/.+/)/}\n\t$0\nend\n", out
    out = output_of('Commands/New Method.plist', stdin: '  bar', env: { 'TM_CURRENT_LINE' => '  bar', 'TM_LINE_INDEX' => '5' })
    assert_equal "  def bar${1/.+/(/}${1:args}${1/.+/)/}\n  \t$0\n  end\n", out
  end

  def run_toggle_block (code, line, index)
    xml = code.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
    output_of('Commands/Toggle ‘do … end’ : ‘{ … }’.tmCommand', stdin: xml,
      env: { 'TM_LINE_NUMBER' => line.to_s, 'TM_LINE_INDEX' => index.to_s, 'TM_SOFT_TABS' => 'YES', 'TM_TAB_SIZE' => '2' })
  end

  def test_toggle_do_end
    assert_equal "[1].each do |x|\n  $0p x, %(é)\nend", run_toggle_block("[1].each { |x| p x, %(é) }", 1, 15)
    assert_equal "a.map { |x| x$0 < 'é' }\n", run_toggle_block("a.map do |x|\n  x < 'é'\nend\n", 2, 3)
  end

  def test_toggle_erb_tags
    cmd = 'Commands/Toggle ERb Tags.tmCommand'
    e = { 'TM_LINE_NUMBER' => '1', 'TM_INPUT_START_LINE' => '1', 'TM_INPUT_START_LINE_INDEX' => '0' }
    assert_equal '<% fo${0}o %>', output_of(cmd, stdin: '<%= foo %>', env: e.merge('TM_LINE_INDEX' => '6'))
    assert_equal '<%- ${0}foo -%>', output_of(cmd, stdin: '<% foo %>', env: e.merge('TM_LINE_INDEX' => '3'))
    # TM_LINE_INDEX counts bytes
    assert_equal '<%= été${0} %>', output_of(cmd, stdin: '<%# été %>', env: e.merge('TM_LINE_INDEX' => '9'))
  end

  def test_make_destructive
    out = output_of('Commands/Make Destructive Call.plist', stdin: 'name.strip # é', env: { 'TM_LINE_INDEX' => '10' })
    assert_equal 'name.strip!$0 # é', out
    # TM_LINE_INDEX counts bytes
    out = output_of('Commands/Make Destructive Call.plist', stdin: '"é".strip', env: { 'TM_LINE_INDEX' => '10' })
    assert_equal '"é".strip!$0', out
  end

  def test_insert_missing_requires
    code = "x = Set.new\n# é\nFileUtils.mkdir_p 'a'\n"
    out = output_of('Commands/Insert Missing Requires.plist', stdin: code, env: { 'TM_LINE_NUMBER' => '2', 'TM_LINE_INDEX' => '4' })
    assert_equal "require \"fileutils\"\nrequire \"set\"\n\nx = Set.new\n# é${0}\nFileUtils.mkdir_p 'a'\n", out
    code = "require \"set\"\nx = Set.new\nputs YAML.dump(x)\n"
    out = output_of('Commands/Insert Missing Requires.plist', stdin: code, env: { 'TM_SELECTED_TEXT' => code })
    assert_equal "require \"set\"\nrequire \"yaml\"\nx = Set.new\nputs YAML.dump(x)\n", out
  end

  def test_require_dropped_file
    lib = File.join(@dir, 'lib', 'foo')
    FileUtils.mkdir_p(lib)
    File.write(File.join(lib, 'bar.rb'), '')
    out = output_of('DragCommands/Require Ruby File.tmDragCommand', env: { 'TM_FILEPATH' => File.join(@dir, 'main.rb'), 'TM_DROPPED_FILE' => 'lib/foo/bar.rb' })
    assert_equal "require \"lib/foo/bar\"\n", out
  end

  def test_snippet_paren
    script = File.join(SUPPORT, 'bin', 'snippet_paren.rb')
    out, err, = Open3.capture3(env, script, chdir: @dir)
    assert_empty err
    assert_equal '(', out
    out, = Open3.capture3(env, script, 'end', chdir: @dir)
    assert_equal ')', out
    out, = Open3.capture3(env('TM_MINIMIZE_PARENS' => 'yes'), script, chdir: @dir)
    assert_equal ' ', out
  end

  # ===============================
  # = Commands using the user’s Ruby =
  # ===============================

  def test_execute_line
    out = output_of('Commands/Execute Line with Ruby.plist', stdin: '[1, 2].sum + 3')
    assert_equal "\n6\n", out
    out = output_of('Commands/Execute Line with Ruby.plist', stdin: 'puts "hi"; 1', env: { 'TM_SELECTED_TEXT' => 'x' })
    assert_equal " hi\n", out
    out = output_of('Commands/Execute Line with Ruby.plist', stdin: '{ a: 1 }')
    assert_equal "\n#{{ a: 1 }.inspect}\n", out
  end

  # Fake osascript and ps: the AppleScript and its arguments are logged.
  def run_in_terminal (processes, env)
    fake_tool('ps', "[ \"$*\" = '-x -o ucomm=' ] || exit 1\nprintf '%s\\n' #{processes.map { |p| "'#{p}'" }.join(' ')}\n")
    fake_tool('osascript', "cat >'#{@dir}/script.applescript'\nprintf '%s\\n' \"$@\" >'#{@dir}/osascript.args'\n")
    output_of('Commands/Run Script in Terminal.tmCommand', stdin: "puts 1\n", env: { 'TM_TERMINAL' => nil, 'TM_TERMINAL_USE_TABS' => nil }.merge(env))
    [ File.read(File.join(@dir, 'script.applescript')), File.read(File.join(@dir, 'osascript.args')).lines(chomp: true) ]
  end

  def test_run_script_in_terminal
    dir = File.join(File.realpath(@dir), %q{it's "a" $dir})
    Dir.mkdir(dir)
    path = File.join(dir, 'x.rb')
    script, args = run_in_terminal(%w[ iTerm ], 'TM_FILEPATH' => path, 'TM_DIRECTORY' => dir, 'TM_RUBY' => '/opt/my ruby')
    assert_equal "puts 1\n", File.read(path)
    assert_match(/tell application "Terminal"/, script)
    q = ->(s) { "'" + s.gsub("'", %q{'\\\\''}) + "'" }
    assert_equal [ '-', "clear; cd #{q.(dir)}; '/opt/my ruby' #{q.(path)}" ], args
    if File.executable?('/usr/bin/osacompile')
      File.write(File.join(@dir, 'compile.applescript'), script)
      out, status = Open3.capture2e('/usr/bin/osacompile', '-o', File.join(@dir, 'compiled.scpt'), File.join(@dir, 'compile.applescript'))
      assert status.success?, out
    end

    script, args = run_in_terminal(%w[ iTerm2 ], 'TM_FILEPATH' => nil, 'TM_DIRECTORY' => nil, 'TM_RUBY' => nil, 'TMPDIR' => @dir)
    assert_match(/tell application "iTerm2"/, script)
    refute_match(/terminal|launch session/, script, 'no pre-3.0 iTerm dictionary')
    assert_match(%r{\Aclear; 'ruby' '(/.+/rubyInTerm\.\w+)'; rm -f '\1'\z}, args[1])
  end

  def test_check_syntax
    fake_tool('open', "echo \"$@\" >>'#{@dir}/open.log'\n")
    out = output_of('Commands/Check Ruby Syntax.plist', stdin: "puts 1\n")
    assert_match(/\AUsing ruby-#{Regexp.escape RUBY_VERSION}\n/, out)
    assert_includes out, 'Syntax OK'
    assert_equal [ '-c', 'warning' ], log('mate')

    out = output_of('Commands/Check Ruby Syntax.plist', stdin: "def foo\n  x = 1\nend\nputs(\n")
    assert_match(/-:2: warning: assigned but unused variable - x/, out)
    assert_equal "txmt://open?line=2&column=1\n", File.read(File.join(@dir, 'open.log'))
    marks = log('mate').each_slice(4).select { |args| args[0] == '--set-mark' }
    assert_includes marks.map(&:last), '2'
    assert marks.all? { |args| args[1].start_with?('warning:') }
  end

  def test_check_erb_syntax
    erb = File.join(RbConfig::CONFIG['bindir'], 'erb')
    skip 'erb not found next to ruby' unless File.executable?(erb)
    logging_tool('mate')
    fake_tool('open', "echo \"$@\" >>'#{@dir}/open.log'\n")
    out = output_of('Commands/Check ERB Syntax.plist', stdin: "<p><%= foo %></p>\n", env: { 'TM_MATE' => File.join(@bin, 'mate'), 'TM_ERB' => erb })
    assert_match(/\AUsing ruby-#{Regexp.escape RUBY_VERSION} \/ /, out)
    assert_includes out, 'Syntax OK'
    out = output_of('Commands/Check ERB Syntax.plist', stdin: "<% if x %>\n<p>\n", env: { 'TM_MATE' => File.join(@bin, 'mate'), 'TM_ERB' => erb })
    assert_match(/-:\d+:/, out)
    assert File.exist?(File.join(@dir, 'open.log'))
  end

  def test_open_require
    logging_tool('mate')
    out = output_of('Commands/Open Require.tmCommand', env: { 'TM_MATE' => File.join(@bin, 'mate'), 'TM_CURRENT_LINE' => 'require "shellwords"' })
    assert_empty out
    assert_equal [ File.join(RbConfig::CONFIG['rubylibdir'], 'shellwords.rb') ], log('mate')

    File.write(File.join(@dir, 'helper.rb'), '')
    output_of('Commands/Open Require.tmCommand', env: { 'TM_MATE' => File.join(@bin, 'mate'), 'TM_DIRECTORY' => @dir, 'TM_CURRENT_LINE' => "  require_relative 'helper'" })
    assert_equal File.join(@dir, 'helper.rb'), log('mate').last

    out = output_of('Commands/Open Require.tmCommand', env: { 'TM_MATE' => File.join(@bin, 'mate'), 'TM_CURRENT_LINE' => "require 'no/such/lib'" })
    assert_match(/Unable to locate ‘no\/such\/lib\.rb’/, out)
  end

  def test_require_string_completion
    out = output_of('Preferences/Completion: require strings.tmPreferences', key: 'completionCommand', env: { 'TM_CURRENT_WORD' => 'fileut' })
    assert_includes out.lines(chomp: true), 'fileutils'
  end

  def test_execute_and_update_markers
    code = "a = [3, 1]\na.sort # =>\n\"é\".upcase # =>\n"
    out = output_of('Commands/Execute and Insert Results.tmCommand', stdin: code)
    assert_equal "a = [3, 1]\na.sort # => [1, 3]\n\"é\".upcase # => \"É\"\n", out
  end

  def test_rcodetools_completion
    file = File.join(@dir, 'x.rb')
    File.write(file, "a = [1, 2]\na.siz\n")
    out = output_of('Commands/Completion: Ruby (rcodetools).tmCommand', stdin: File.read(file),
      env: { 'TM_FILEPATH' => file, 'TM_LINE_NUMBER' => '2', 'TM_LINE_INDEX' => '5', 'TM_CURRENT_WORD' => 'siz' })
    assert_equal 'e', out
  end

  # =============
  # = RubyMate  =
  # =============

  def run_rubymate (file, code, command: 'Commands/Run.tmCommand', env: {})
    path = File.join(@dir, file)
    File.write(path, code)
    out, err, status = run_item(command, stdin: code, env: { 'TM_FILEPATH' => path, 'TM_DIRECTORY' => @dir }.merge(env))
    assert status.success?, err
    assert_empty err
    out
  end

  def test_run_script
    out = run_rubymate('hello.rb', "puts 'Hello <world>'\nwarn 'oops'\n")
    assert_includes out, 'Hello &lt;world>'
    assert_includes out, 'oops'
    assert_includes out, "ruby #{RUBY_VERSION}"
  end

  def test_run_script_exception_report
    out = run_rubymate('boom.rb', "def charlie\n  sheen\nend\ncharlie\n")
    # Executor creates TM_ERROR_FD with IO.pipe, which is close-on-exec since
    # Ruby 2.0, so the script cannot write the report until Bundle Support
    # clears that flag.
    skip 'TM_ERROR_FD is close-on-exec (Bundle Support executor.rb)' if out.include?('Bad file descriptor')
    assert_includes out, "<div id='exception_report' class='framed'>"
    assert_match(/<strong>NameError:<\/strong> undefined local variable or method ‘sheen’/, out)
    assert_match(%r{href='txmt://open\?line=2&amp;url=file://[^']*boom\.rb'>method (Object#)?charlie</a>}, out)
  end

  def test_run_focused_unit_test
    test = <<~RUBY
      require 'minitest/autorun'

      class TestFoo < Minitest::Test
        def test_passes
          assert true
        end

        def test_fails
          nope
        end
      end
    RUBY
    out = run_rubymate('foo_test.rb', test, command: 'Commands/Run focused unit test.plist', env: { 'TM_LINE_NUMBER' => '5' })
    assert_includes out, 'Run options: --name=test_passes'
    assert_includes out, '<div class="test ok">1 runs, 1 assertions, 0 failures, 0 errors'

    out = run_rubymate('foo_test.rb', test, command: 'Commands/Run focused unit test.plist', env: { 'TM_LINE_NUMBER' => '9' })
    assert_includes out, '<div class="test fail">1 runs, 0 assertions, 0 failures, 1 errors'
    assert_match(%r{<a class='near' href='txmt://open\?line=9&amp;url=file://[^']*foo_test\.rb'>method (TestFoo#)?test_fails</a>}, out)
  end

  # ===========
  # = RakeMate =
  # ===========

  def test_rake_task_runner
    rake = fake_tool('rake', <<~'SH')
      if [ "$1" = --tasks ]; then printf 'rake build  # Build it\nrake test   # Run tests\n'; exit 0; fi
      printf 'ran %s\n' "$*"
      printf '.E.' >&2
    SH
    script = <<~RUBY
      require 'run_rake_task'
      p fetch_rake_tasks.lines.grep(/^rake\\s+(\\S+)/) { |t| t.split[1] }
      p $?.exited?
      run_rake_task('test', 'A=b c') { |line| p line }
      chars = []
      run_rake_task('x') { |str, mode| chars << str; mode == :line_by_line && str.start_with?('ran') ? :char_by_char : mode }
      p chars
    RUBY
    out, err, status = Open3.capture3(env('TM_RAKE' => rake), RbConfig.ruby, '-w', '-I', File.join(SUPPORT, 'RakeMate'), '-e', script, chdir: @dir)
    assert status.success?, err
    assert_empty err
    assert_equal <<~OUT, out
      ["build", "test"]
      true
      "ran test A=b c\\n"
      ".E."
      ["ran x\\n", ".", "E", "."]
    OUT
  end

  # ==================
  # = Documentation  =
  # ==================

  def test_ri_to_html
    ri = fake_tool('ri', <<~'SH')
      if [ "$1" = --version ]; then echo "ri 7.0.0"; exit; fi
      printf '# Array#each\n\n(from ruby core)\n---\n    each {|element| ... } -> self\n\nCalls the block, see Enumerable#map & <b>.\n'
    SH
    out, err, status = Open3.capture3(env('TM_RUBY_RI' => ri), File.join(SUPPORT, 'bin', 'ri_to_html'), 'Array#each', chdir: @dir)
    assert status.success?, err
    assert_empty err
    assert out.start_with?("\u{FEFF}")
    assert_includes out, 'Documentation for “Array#each”'
    assert_includes out, %q{<h1><a href='javascript:lookup(&quot;Array&quot;)' title='Lookup ‘Array’'>Array</a>#}
    assert_includes out, '<hr>'
    assert_includes out, %q{<a href='javascript:lookup(&quot;Enumerable\#map&quot;)' title='Lookup ‘Enumerable#map’'>map</a>}
    assert_includes out, '&amp; &lt;b>'
  end

  # ==========================
  # = Bundle’s own test suite =
  # ==========================

  def test_executable_find
    out, err, status = Open3.capture3(env, RbConfig.ruby, '-w', File.join(SUPPORT, 'test', 'test_executable.rb'))
    assert status.success?, out + err
    assert_match(/0 failures, 0 errors/, out)
  end
end
