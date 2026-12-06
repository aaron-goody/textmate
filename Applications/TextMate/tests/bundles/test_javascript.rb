require_relative 'helper'
require 'tmpdir'

# Runs the JavaScript bundle’s Ruby-based commands the way TextMate does.
class TestJavaScriptBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'JavaScript.tmbundle')

  def run_command (file, stdin: '', env: {})
    item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))
    Dir.mktmpdir do |dir|
      script = File.join(dir, 'command')
      File.write(script, item['command'])
      File.chmod(0755, script)
      env = {
        'PATH'              => "#{File.join(BundleSupportTest::SUPPORT, 'bin')}:#{ENV['PATH']}",
        'TM_BUNDLED_RUBY'   => RbConfig.ruby,
        'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      }.merge(env)
      Open3.capture3(env, script, stdin_data: stdin, chdir: dir)
    end
  end

  def toggle (str)
    out, err, status = run_command('Toggle Quote Style.tmCommand', stdin: str)
    assert status.success?, err
    out
  end

  def test_copy_as_bookmarklet
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'pbcopy'), "#!/bin/sh\ncat > '#{dir}/clipboard'\n")
      File.chmod(0755, File.join(dir, 'pbcopy'))
      src = "// a comment\nvar s = \"héllo  wörld\";\n\tif (x < 1) {  alert('hi'); }  \n  // indented comment\ndone();\n"
      bookmarklet = "javascript:var%20s%20=%20%22h%C3%A9llo%20w%C3%B6rld%22;if%20(x%20<%201)%20{%20alert(%27hi%27);%20}done();"
      out, err, status = run_command('Copy as Bookmarklet to Clipboard.tmCommand', stdin: "// javascript:old\n" + src, env: { 'PATH' => "#{dir}:#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}" })
      assert status.success?, err
      assert_empty err
      assert_equal "// #{bookmarklet}\n#{src}", out.force_encoding('UTF-8')
      assert_equal bookmarklet, File.read(File.join(dir, 'clipboard'))
    end
  end

  def test_toggle_quote_style
    assert_equal %q{'it\'s "x"'},   toggle(%q{"it's \"x\""})
    assert_equal %q{`it's \`y\``},  toggle(%q{'it\'s `y`'})
    assert_equal %q{"say \"ü\""},   toggle(%q{`say "ü"`})
    assert_equal %q{plain},         toggle(%q{plain})
  end

  def test_documentation_for_word
    out, _, status = run_command('Documentation for Word.plist', stdin: "Array.prototype.map\n")
    assert_equal 205, status.exitstatus
    assert_equal "<meta http-equiv='Refresh' content='0;URL=https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/prototype/map'>", out

    out, _, status = run_command('Documentation for Word.plist', stdin: 'catch')
    assert_equal 205, status.exitstatus
    assert_match(%r{/Statements/try\.\.\.catch'>\z}, out)

    _, err, status = run_command('Documentation for Word.plist', stdin: 'frobnicate')
    assert_equal 206, status.exitstatus
    assert_equal 'Unable to find documentation for term: frobnicate', err
  end
end
