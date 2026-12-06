require_relative 'helper'
require 'tmpdir'

class TestBundleDevelopmentBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Bundle Development.tmbundle')
  BIN    = File.join(BUNDLE, 'Support', 'bin')

  def env_for (tmp)
    {
      'HOME'              => tmp,
      'TMPDIR'            => tmp,
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      'BASH_ENV'          => BundleSupportTest.lib('bash_init.sh'),
      'TM_BASH_INIT'      => File.join(tmp, 'none'),
      'TM_DIRECTORY'      => tmp,
      'PATH'              => "#{tmp}/bin:#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      'LC_CTYPE'          => 'en_US.UTF-8',
      'RUBYLIB'           => BundleSupportTest.lib(''),
    }
  end

  def command_code (name)
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    OSX::PropertyList.load(File.binread(path))['command']
  end

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  def run_command (name, stdin: '', env: {})
    code = command_code(name)
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      out, err, status = Open3.capture3(env_for(tmp).merge(env), script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
      [ out.force_encoding('UTF-8'), err, status ]
    end
  end

  def assert_command (expected, name, input, env: {}, exit_code: 0)
    out, err, status = run_command(name, stdin: input, env: env)
    assert_equal exit_code, status.exitstatus, "#{name} failed: #{err}"
    assert_empty err
    assert_equal expected, out
  end

  # Run a Support/bin script with arguments, in dir.
  def run_script (name, *args, dir:, stub_osascript: false)
    env = env_for(dir)
    if stub_osascript
      FileUtils.mkdir_p(File.join(dir, 'bin'))
      File.write(File.join(dir, 'bin', 'osascript'), "#!/bin/sh\necho \"$*\" > \"$HOME/osascript.args\"\n")
      File.chmod(0755, File.join(dir, 'bin', 'osascript'))
    end
    script = File.join(BIN, name)
    Open3.capture3(env, [ script, script ], *args, chdir: dir, unsetenv_others: true)
  end

  def write_plist (path, obj)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, obj.to_plist)
  end

  def test_help_scope_conventions
    assert_command %{<html><head><meta http-equiv="Refresh" content="0; URL=https://macromates.com/manual/en/language_grammars#naming_conventions"></head><body></body></html>\n},
      'Help: Scope Conventions', ''
  end

  def test_optimize_regex_alternations
    assert_command 'foo(ba(r|z))?', 'Optimize Regex Alternations', "foo\nfoobar\nfoobaz\n"
    assert_command '(cat|dog)', 'Optimize Regex Alternations', "cat\ndog\n"
    assert_command 'abc', 'Optimize Regex Alternations', "abc\n"
    # Characters, not bytes: “é” and “è” share their first UTF-8 byte.
    assert_command 'caf(é|è)', 'Optimize Regex Alternations', "café\ncafè\n"
  end

  def test_deoptimize_regex_alternations
    assert_command "foo\nfoobar\nfoobaz\n", 'Deoptimize Regex Alternations', 'foo(bar|baz)?'
    assert_command "cat\ndog\n", 'Deoptimize Regex Alternations', "(dog|cat)\n"
  end

  def test_new_captures_rule
    scope = "captures = {\n\t1 = { name = 'a.b' };\n\t3 = { name = 'c' };\n};"
    env = { 'TM_LINE_NUMBER' => '2', 'TM_INPUT_START_LINE' => '1' }
    assert_command "captures = {\n\t1 = { name = 'a.b' };\n\t${1:2} = { name = '$2'; };$0\n\t3 = { name = 'c' };\n};",
      'New Captures Rule', scope, env: env
    assert_command "7", 'New Captures Rule', "7", env: { 'TM_SELECTED_TEXT' => '7' }
  end

  def test_scope_completion_single_match
    env = {
      'TM_SCOPE'        => 'source.plist.textmate.grammar string.quoted.single.scope.plist',
      'TM_CURRENT_LINE' => "name = 'comment.block.docu",
      'TM_LINE_INDEX'   => "name = 'comment.block.docu".bytesize.to_s,
    }
    assert_command 'mentation.', 'Scope Completion', '', env: env
    env['TM_SCOPE'] = 'source.plist.textmate.grammar string.quoted.single.scope.root.plist'
    env['TM_CURRENT_LINE'] = "scopeName = 'tex"
    env['TM_LINE_INDEX'] = env['TM_CURRENT_LINE'].bytesize.to_s
    assert_command 't.', 'Scope Completion', '', env: env
  end

  def test_textmate_variable
    out, err, status = run_command('TextMate Variable (ENV)', env: { 'TM_FOO' => '1' })
    assert status.success?, err
    assert_match(/\AENV\['\$\{1\|(TM_\w+,)*TM_FOO(,TM_\w+)*\|\}'\]\z/, out)
  end

  def test_show_scope_score_manager
    code = command_code('Show Scope (HTML)')[/^module Textpow\b.*?^end$/m]
    refute_nil code
    mod = Module.new
    mod.module_eval(code)
    scorer = mod::Textpow::ScoreManager.new
    ref = 'source.ruby string.quoted.double.ruby'
    assert_operator scorer.score('string', ref), :>, scorer.score('source', ref)
    assert_operator scorer.score('string.quoted', ref), :>, scorer.score('string', ref)
    assert_operator scorer.score('source string', ref), :>, scorer.score('string', ref)
    assert_equal 0, scorer.score('comment', ref)
    assert_equal 0, scorer.score('source - string', ref)
    assert_operator scorer.score('comment, string', ref), :>, 0
  end

  def test_validate_bundle
    Dir.mktmpdir do |dir|
      bundle = File.join(dir, 'Test.tmbundle')
      write_plist(File.join(bundle, 'Syntaxes', 'Test.tmLanguage'), {
        'name' => 'Test', 'scopeName' => 'source.test',
        'patterns' => [ { 'name' => 'keyword.control.test' }, { 'name' => 'bogus.scope.test' } ],
        'repository' => { 'x' => { 'contentName' => 'not.legal' } },
      })
      write_plist(File.join(bundle, 'Commands', 'Global.tmCommand'), { 'name' => 'Global', 'uuid' => 'AAAA-1' })
      write_plist(File.join(bundle, 'Snippets', 'Scoped.tmSnippet'), { 'name' => 'Scoped', 'uuid' => 'AAAA-2', 'scope' => 'source.test' })
      %w[ Macros Preferences ].each { |d| FileUtils.mkdir_p(File.join(bundle, d)) }

      out, err, status = run_script('validate_bundle.rb', bundle, dir: dir)
      assert status.success?, err
      assert_empty err
      assert_equal [ "Test.tmbundle: Global (AAAA-1) has a global scope.", 'bogus.scope.test', 'not.legal' ], out.split("\n").sort

      out, = run_script('validate_bundle.rb', '--skip-global-scopes', bundle, dir: dir)
      assert_equal [ 'bogus.scope.test', 'not.legal' ], out.split("\n").sort
    end
  end

  def test_validate_uuids
    Dir.mktmpdir do |dir|
      write_plist(File.join(dir, 'A.tmbundle', 'Commands', 'a.tmCommand'), { 'uuid' => 'SAME' })
      write_plist(File.join(dir, 'B.tmbundle', 'Snippets', 'b.tmSnippet'), { 'uuid' => 'SAME' })
      write_plist(File.join(dir, 'B.tmbundle', 'Snippets', 'c.tmSnippet'), { 'uuid' => 'OTHER' })
      out, err, status = run_script('validate_uuids.rb', dir, dir: dir)
      assert_equal 1, status.exitstatus, err
      assert_empty err
      assert_includes out, "UUID Duplicates:\n\nSAME\n"
      assert_includes out, "  #{dir}/A.tmbundle/Commands/a.tmCommand"
      assert_includes out, "  #{dir}/B.tmbundle/Snippets/b.tmSnippet"
      refute_includes out, 'OTHER'

      FileUtils.rm(File.join(dir, 'A.tmbundle', 'Commands', 'a.tmCommand'))
      out, err, status = run_script('validate_uuids.rb', dir, dir: dir)
      assert status.success?, err
      assert_empty out
    end
  end

  def test_sort_bundle
    Dir.mktmpdir do |dir|
      uuid1, uuid2 = 'A1B2C3D4-0000-1111-2222-333344445555', 'F1E2D3C4-6666-7777-8888-999900001111'
      write_plist(File.join(dir, 'info.plist'), { 'name' => 'Test', 'uuid' => 'X' })
      write_plist(File.join(dir, 'Commands', 'a.tmCommand'), { 'name' => 'A', 'uuid' => uuid1 })
      write_plist(File.join(dir, 'Snippets', 'b.tmSnippet'), { 'name' => 'B', 'uuid' => uuid2 })

      out, err, status = run_script('sort_bundle.rb', dir: dir, stub_osascript: true)
      assert status.success?, err
      assert_empty err
      assert_equal "Snippets\nCommands\n", out

      separator = OSX::PropertyList.load(File.read(File.join(dir, 'Commands', 'separator.tmCommand')))
      assert_equal '========Commands=========', separator['name']
      assert_match(/\A(?:[0-9A-F]{6}-){5}[0-9A-F]{6}\z/, separator['uuid'])

      order = OSX::PropertyList.load(File.read(File.join(dir, 'info.plist')))['ordering']
      snippets_separator = OSX::PropertyList.load(File.read(File.join(dir, 'Snippets', 'separator.tmSnippet')))['uuid']
      assert_equal [ snippets_separator, uuid2, separator['uuid'], uuid1 ], order
      assert_equal "-e tell app \"TextMate\" to reload bundles\n", File.read(File.join(dir, 'osascript.args'))
    end
  end
end
