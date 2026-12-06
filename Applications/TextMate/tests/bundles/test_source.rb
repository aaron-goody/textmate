require_relative 'helper'
require 'tmpdir'

class TestSourceBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Source.tmbundle')

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  def run_command (name, stdin: '', env: {})
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      full_env = {
        'HOME'              => tmp,
        'TMPDIR'            => tmp,
        'TM_BUNDLED_RUBY'   => RbConfig.ruby,
        'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
        'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
        'BASH_ENV'          => BundleSupportTest.lib('bash_init.sh'),
        'TM_BASH_INIT'      => File.join(tmp, 'none'),
        'TM_DIRECTORY'      => tmp,
        'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        'LC_CTYPE'          => 'en_US.UTF-8',
        'RUBYLIB'           => BundleSupportTest.lib(''),
      }.merge(env)
      out, err, status = Open3.capture3(full_env, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
      [ out.force_encoding('UTF-8'), err, status ]
    end
  end

  def assert_command (expected, name, input, env: {}, exit_code: 0)
    out, err, status = run_command(name, stdin: input, env: env)
    assert_equal exit_code, status.exitstatus, "#{name} failed: #{err}"
    assert_empty err
    assert_equal expected, out
  end

  # Continue Line Comment: the shell code in the snippet’s backticks maps the
  # comment.line.«type» scope to the comment characters.
  def test_continue_line_comment
    content = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Snippets', 'Continue line comment.plist')))['content']
    code = content[/`(.*)`/m, 1].gsub(/\\([\\`$])/, '\1') # snippet escapes
    {
      'source.c comment.line.double-slash.c'                        => '//',
      'source.shell comment.line.number-sign.shell'                 => '#',
      'source.tex comment.line.percentage.tex'                      => '%',
      'source.lisp comment.line.semicolon.lisp meta.x'              => ';',
      'source.x comment.line.backtick.x'                            => '`',
    }.each do |scope, expected|
      out, err, status = Open3.capture3({ 'TM_SCOPE' => scope }, '/bin/bash', '-c', code)
      assert status.success?, err
      assert_empty err
      assert_equal expected, out.chomp, scope
    end
  end

  def test_align_assignments
    input = "a = 1\nlong_name += 2\nx == y\n"
    assert_command "a          = 1\nlong_name += 2\nx == y\n", 'Align Assignments', input, env: { 'TM_SELECTED_TEXT' => input }
    # Without a selection: the block of lines around the caret with the same indent.
    input = "foo = 1\nbarbaz = 2\n\n  q = 3\n"
    assert_command "foo    = 1\nbarbaz = 2\n\n  q = 3\n", 'Align Assignments', input, env: { 'TM_LINE_NUMBER' => '1' }
    # Fallback: “key: value” pairs.
    input = "a: 1\nlonger: 2\n"
    assert_command "a:      1\nlonger: 2\n", 'Align Assignments', input, env: { 'TM_SELECTED_TEXT' => input }
  end

  def test_toggle_line_comment
    env = { 'TM_COMMENT_START' => '# ' }
    assert_command "  # foo ${0}bär\n", 'Comment Line / Selection', "  foo bär\n", env: env.merge('TM_LINE_INDEX' => '6')
    # The caret is after “ä” (byte offset 8 in “# bär”, character offset 7).
    assert_command "b\\$ä${0}r\n", 'Comment Line / Selection', "# b$är\n", env: env.merge('TM_LINE_INDEX' => '6')
    assert_command "${0:# a\n#   b\n}", 'Comment Line / Selection', "a\n  b\n", env: env.merge('TM_SELECTED_TEXT' => "a\n  b\n")
    assert_command "${0:a\n  b\n}", 'Comment Line / Selection', "# a\n#   b\n", env: env.merge('TM_SELECTED_TEXT' => "# a\n#   b\n")
  end

  def test_toggle_block_comment
    env = { 'TM_COMMENT_START' => '/* ', 'TM_COMMENT_END' => ' */', 'TM_COMMENT_MODE' => 'block' }
    sel = "int a;\nint b;\n"
    assert_command "${0:/* int a;\nint b; */\n}", 'Comment Line / Selection', sel, env: env.merge('TM_SELECTED_TEXT' => sel)
    sel = "/* int a;\nint b; */\n"
    assert_command "${0:int a;\nint b;\n}", 'Comment Line / Selection', sel, env: env.merge('TM_SELECTED_TEXT' => sel)
  end

  def test_insert_block_comment
    env = { 'TM_COMMENT_START' => '# ', 'TM_COMMENT_START_2' => '/*', 'TM_COMMENT_END_2' => '*/' }
    assert_command "/*\n\t$0\n*/", 'Insert Block Comment', '', env: env
    assert_command "/*\na \\$b\n*/\n", 'Insert Block Comment', "a $b\n", env: env
    _, _, status = run_command('Insert Block Comment', env: { 'TM_COMMENT_START' => '# ' })
    assert_equal 206, status.exitstatus
  end

  def test_toggle_case
    { 'AFooBar' => 'a_foo_bar', 'a_foo_bar' => 'aFooBar', 'aFooBar' => 'AFooBar', 'URLString' => 'url_string', '@ivarName' => '@IvarName' }.each do |from, to|
      assert_command to, 'Toggle camelCase / snake_case / PascalCase', from
    end
  end

  def test_toggle_quotes
    assert_command %q{'a "b"'}, 'Toggle Single / Double String Quotes', %q{"a "b""}
    assert_command %Q{"multi\nline"}, 'Toggle Single / Double String Quotes', %Q{'multi\nline'}
    assert_command 'plain', 'Toggle Single / Double String Quotes', 'plain'
  end

  def test_insert_terminator
    assert_command 'foo(\$x);$0', 'and Insert Terminator', "foo($x);;  \n"
    assert_command 'x.$0', 'and Insert Terminator', 'x', env: { 'TM_LINE_TERMINATOR' => '.' }
  end

  def test_wrap_and_unwrap_braces
    assert_command "{a}", 'Wrap in Braces', 'a'
    assert_command "\t{\n\t\tx;\n\t\ty;\n\t}\n", 'Wrap in Braces', "\tx;\n\ty;\n", env: { 'TM_INPUT_START_LINE_INDEX' => '0' }
    assert_command "x;\ny;\n", 'Unwrap Braces', "{\n  x;\n  y;\n}", env: { 'TM_SOFT_TABS' => 'YES', 'TM_TAB_SIZE' => '2' }
    assert_command '}', 'Unwrap Braces', 'nope'
  end

  def test_insert_comment_header
    out, err, status = run_command('Insert Comment Header', env: {
      'TM_FILENAME' => 'main.c', 'TM_PROJECT_DIRECTORY' => '/src/Proj', 'TM_COMMENT_START' => '/*', 'TM_COMMENT_END' => '*/',
      'TM_FULLNAME' => 'Jane Doe', 'TM_ORGANIZATION_NAME' => 'ACME' })
    assert status.success?, err
    lines = out.lines
    assert_equal "/*\n", lines[0]
    assert_equal "   main.c\n", lines[1]
    assert_equal "   Proj\n", lines[2]
    assert_match(/\A   Created by Jane Doe on \d{4}-\d\d-\d\d\.\n\z/, lines[4])
    assert_match(/\A   Copyright \d{4} ACME\. All rights reserved\.\n\z/, lines[5])
    assert_equal [ "*/\n", '$0' ], lines[6..]
  end

  def test_reformat_comment
    input = "# " + (["word"] * 20).join(" ") + "\n"
    out, err, status = run_command('Reformat Comment', stdin: input, env: { 'TM_COLUMNS' => '30', 'TM_SOFT_TABS' => 'YES' })
    assert status.success?, err
    assert_empty err
    assert_equal [ "# word word word word word\n" ] * 4, out.lines
  end

  def test_tabify
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'f ü.txt')
      text = "a\n    b\n        c\n"
      File.write(file, text)
      assert_command "a\n\tb\n\t\tc\n", 'Convert Spaces to Tabs (Estimating Indent)', text, env: { 'TM_FILEPATH' => file }
      assert_command "x\ny\n", 'Convert Spaces to Tabs (Estimating Indent)', "x\ny\n", env: { 'TM_FILEPATH' => file }
    end
  end

  def test_reindent_script
    out, err, status = Open3.capture3({ 'TM_BUNDLED_RUBY' => RbConfig.ruby, 'PATH' => "#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin" },
      File.join(BUNDLE, 'Support', 'bin', 'reindent.rb'), '-i', '\{\s*$', '-d', '^\s*\}', stdin_data: "a {\nb {\nc\n}\n}\n")
    assert status.success?, err
    assert_equal "a {\n  b {\n    c\n  }\n}\n", out
  end
end
