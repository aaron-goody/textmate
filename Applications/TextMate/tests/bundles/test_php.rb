require_relative 'helper'
require 'fileutils'
require 'tmpdir'

# PHP bundle commands, run the way TextMate runs them: the command script is
# written to a file and executed with Bundle Support’s bin (and so tmruby)
# on PATH. php itself is faked, so the tests do not need it installed.
class TestPHPBundle < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'PHP.tmbundle')
  SUPPORT = File.join(BUNDLE, 'Support')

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

  def run_item (file, stdin: '', env: {})
    item   = OSX::PropertyList.load(File.binread(File.join(BUNDLE, file)))
    script = File.join(@dir, 'command')
    code   = item['command']
    code   = "#!/bin/sh\n#{code}" unless code.start_with?('#!') # TextMate runs these with sh
    File.write(script, code)
    File.chmod(0755, script)
    env = {
      'PATH'              => [ @bin, File.join(BundleSupportTest::SUPPORT, 'bin'), ENV['PATH'] ].join(':'),
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_BUNDLE_SUPPORT' => SUPPORT,
      'TM_FILEPATH'       => nil,
      'TM_PHP'            => nil,
      'PHP_INCLUDE_PATH'  => nil,
      'LANG'              => 'en_US.UTF-8',
      'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
    }.merge(env)
    Open3.capture3(env, script, stdin_data: stdin, chdir: @dir)
  end

  def test_post_doc_function
    doc = "<?php\n\nfunction foo(array $bar, $baz = 1) {\n}\n"
    out, err, status = run_item('Commands/Post-doc.tmCommand', stdin: doc, env: { 'TM_LINE_NUMBER' => '2' })
    assert status.success?, err
    assert_empty err
    assert_equal <<~'SNIPPET'.chomp, out
      /**
       * ${1:undocumented function}
       *
       * @param ${2:array} \$bar $3
       * @param ${4:string} \$baz $5
       * @return ${6:void}
       * @author ${PHPDOC_AUTHOR:$TM_FULLNAME}$7
       */$0
    SNIPPET
  end

  def test_post_doc_class_and_variable
    out, = run_item('Commands/Post-doc.tmCommand', stdin: "<?php\nclass Foo {\n", env: { 'TM_LINE_NUMBER' => '1' })
    assert_match(/undocumented class /, out)
    assert_match(/@package \$\{2:default\}/, out)
    out, = run_item('Commands/Post-doc.tmCommand', stdin: "  private $x;\n", env: { 'TM_LINE_NUMBER' => '0' })
    assert_match(/undocumented variable/, out)
    refute_match(/@author/, out)
  end

  def test_wrap_docblock
    out, err, status = run_item('Commands/Wrap Docblock at 80 Characters.tmCommand', env: { 'TM_COLUMN_NUMBER' => '84', 'TM_CURRENT_LINE' => '   * ' + 'x' * 78 })
    assert status.success?, err
    assert_equal "\n   * ", out
    out, = run_item('Commands/Wrap Docblock at 80 Characters.tmCommand', env: { 'TM_COLUMN_NUMBER' => '10', 'TM_CURRENT_LINE' => '   * abc' })
    assert_equal ' ', out
  end

  def test_include_dropped_file
    env = { 'TM_DROPPED_FILE' => '../lib/inc/foo.php', 'TM_DROPPED_FILEPATH' => '/srv/app/lib/inc/foo.php', 'TM_MODIFIER_FLAGS' => 'CONTROL|OPTION', 'PHP_INCLUDE_PATH' => '/srv/app/lib:/other' }
    out, err, status = run_item('DragCommands/Include dropped file.tmDragCommand', env: env)
    assert status.success?, err
    assert_empty err
    assert_equal "require_once 'inc/foo.php';\n", out
    out, = run_item('DragCommands/Include dropped file.tmDragCommand', env: env.merge('TM_MODIFIER_FLAGS' => '', 'PHP_INCLUDE_PATH' => nil))
    assert_equal "include '../lib/inc/foo.php';\n", out
  end

  def run_tooltip (line, index)
    dialog = fake_tool('dialog', "printf '%s\\n' \"$@\" >'#{@dir}/tooltip'\n")
    out, err, status = run_item('Commands/Function Tooltip.tmCommand', env: { 'DIALOG' => dialog, 'TM_CURRENT_WORD' => '', 'TM_CURRENT_LINE' => line, 'TM_LINE_INDEX' => index.to_s })
    assert status.success?, err
    assert_empty out
    File.read(File.join(@dir, 'tooltip'))
  end

  def test_function_tooltip_highlights_current_argument
    tip = run_tooltip("str_replace($a, $b, ", 20)
    assert_match(/<b><span class="type">mixed<\/span>&nbsp;\$subject<\/b>/, tip)
    assert_match(/str_replace/, tip)
    # foo() is unknown, so the tooltip is for str_replace; commas inside the
    # nested call do not count.
    line = "str_replace(foo($x, $y), "
    tip = run_tooltip(line, line.size)
    assert_match(/<b><span class="type">mixed<\/span>&nbsp;\$replace<\/b>/, tip)
    assert_equal 1, tip.scan('<b>').size
  end

  def test_completion_list_has_namespaced_names
    choices = OSX::PropertyList.load(File.read(File.join(SUPPORT, 'functions.plist')))
    assert choices.any? { |c| c['display'] == 'MongoDB\BSON\UTCDateTime' }
  end

  def test_function_tooltip_nested_call
    # Inside foo_unknown(…) no docs are found, so it falls back to the outer call.
    tip = run_tooltip("strlen(foo_unknown(", 'strlen(foo_unknown('.size)
    assert_match(/strlen/, tip)
  end

  def test_completion_list_loads
    choices = OSX::PropertyList.load(File.read(File.join(SUPPORT, 'functions.plist')))
    assert_kind_of Array, choices
    refute_empty choices
  end

  def test_validate_syntax
    php = fake_tool('php', <<~'SH')
      if [ "$1" = -v ]; then echo "PHP 8.4.1 (cli) (built: Nov 1 2026)"; exit; fi
      cat >/dev/null
      echo "PHP Parse error:  syntax error, unexpected end of file in - on line 3"
    SH
    fake_tool('open', "echo \"$@\" >'#{@dir}/open.log'\n")
    out, err, status = run_item('Commands/Validate syntax.plist', stdin: "<?php\nfoo(\n", env: { 'TM_PHP' => php })
    assert status.success?, err
    assert_equal "Running syntax check with PHP 8.4.1 (cli)…\nPHP Parse error:  syntax error, unexpected end of file  on line 3\n", out
    assert_equal "txmt://open?line=3&column=1\n", File.read(File.join(@dir, 'open.log'))
  end

  def test_run_php
    php = fake_tool('php', <<~'SH')
      if [ "$1" = -v ]; then echo "PHP 8.4.1 (cli) (built: Nov 1 2026)"; exit; fi
      echo "args: $*"
      echo "PHP Warning:  oops in /tmp/x.php on line 7" >&2
    SH
    out, err, status = run_item('Commands/Run PHP.plist', stdin: "<?php echo 1;\n", env: { 'TM_PHP' => php })
    assert status.success?, err
    assert_match(/running PHP 8\.4\.1 \(cli\)/, out)
    assert_match(/args: -d display_errors=0 -d log_errors=1 -d error_log= \S+\.php/, out)
    assert_match(%r{in <a href="txmt://open\?line=7"> /tmp/x\.php on line 7</a>}, out)
  end

  # Commands that run php declare it, so TextMate finds Homebrew’s or
  # MacPorts’ php (macOS has none) and passes it as TM_PHP.
  def test_php_requirement
    [ 'Insert Call to Parent.tmCommand', 'Run PHP.plist', 'Validate syntax.plist' ].each do |name|
      item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', name)))
      req = item['requiredCommands'].to_a.find { |r| r['command'] == 'php' } or flunk "#{name} does not require php"
      assert_equal 'TM_PHP', req['variable'], name
      assert_equal %w[ /opt/homebrew/bin/php /usr/local/bin/php /opt/local/bin/php ], req['locations'], name
    end
    Dir.glob(File.join(BUNDLE, 'Commands', '*')).each do |path|
      refute_match(/\A#!.*\bphp\b/, OSX::PropertyList.load(File.binread(path))['command'].to_s, "#{File.basename(path)}: run php through TM_PHP")
    end
  end

  def test_insert_call_to_parent_runs_tm_php
    php = fake_tool('php', "printf '%s|' \"$@\"; cat\n")
    out, err, status = run_item('Commands/Insert Call to Parent.tmCommand', stdin: 'doc', env: { 'TM_PHP' => php })
    assert status.success?, err
    assert_equal "-f|#{SUPPORT}/lib/insert_call_to_parent.php|doc", out
  end

  def test_insert_call_to_parent
    php = ENV['TM_PHP'] || %w[ /opt/homebrew/bin/php /usr/local/bin/php /opt/local/bin/php ].find { |p| File.executable?(p) } or skip 'php not found'
    doc = "<?php\nclass A extends B {\n  function foo($a, array $b = array(1, 2)) {\n    \n  }\n}\n"
    out, err, status = run_item('Commands/Insert Call to Parent.tmCommand', stdin: doc, env: { 'TM_PHP' => php, 'TM_CURRENT_WORD' => '', 'TM_LINE_NUMBER' => '4' })
    assert status.success?, err
    assert_equal 'parent::foo(${1:\$a}, ${2:\$b});$0', out
    out, = run_item('Commands/Insert Call to Parent.tmCommand', stdin: "<?php\n", env: { 'TM_PHP' => php, 'TM_CURRENT_WORD' => '', 'TM_LINE_NUMBER' => '1', 'TM_SOFT_TABS' => 'NO' })
    assert_equal "parent\t", out
  end

  # create_function() is gone since PHP 8.
  def test_support_php_uses_no_removed_functions
    Dir.glob(File.join(SUPPORT, '**', '*.php')).each do |path|
      refute_match(/\bcreate_function\s*\(/, File.read(path), path)
    end
  end

  def test_textmate_php_error_handler
    php = ENV['TM_PHP'] || %w[ /opt/homebrew/bin/php /usr/local/bin/php /opt/local/bin/php ].find { |p| File.executable?(p) } or skip 'php not found'
    lib = File.join(SUPPORT, 'textmate.php')
    out, err, status = Open3.capture3(php, '-d', 'display_errors=0', '-r', "define('TEXTMATE_ERRORS', 1); include #{lib.inspect}; echo 'ok'; trigger_error('x', E_USER_WARNING);")
    assert status.success?, err
    assert out.start_with?('ok'), out
    assert_operator out.size, :>, 2, 'error handler is printed at shutdown'
    out, = Open3.capture2(php, '-r', "define('TEXTMATE_ERRORS', 1); include #{lib.inspect}; echo 'ok';")
    assert_equal 'ok', out
  end

  def test_jump_to_included_file
    File.write(File.join(@dir, 'inc.php'), '')
    mate = fake_tool('mate', "echo \"$@\" >'#{@dir}/mate.log'\n")
    support = File.join(@dir, 'support')
    FileUtils.cp_r(BundleSupportTest::SUPPORT, support)
    FileUtils.cp(mate, File.join(support, 'bin', 'mate'))
    out, err, status = run_item('Commands/Jump to Included File.tmCommand', stdin: "<?php\nrequire_once 'inc.php';\n",
      env: { 'TM_SUPPORT_PATH' => support, 'TM_DIRECTORY' => @dir, 'TM_CURRENT_LINE' => '' })
    assert status.success?, err
    assert_empty out
    assert_equal "-l 1:1 #{File.join(@dir, 'inc.php')}\n", File.read(File.join(@dir, 'mate.log'))

    out, = run_item('Commands/Jump to Included File.tmCommand', stdin: '', env: { 'TM_DIRECTORY' => @dir, 'TM_CURRENT_LINE' => "include('missing.php');" })
    assert_match(/File not found: missing\.php/, out)
  end
end
