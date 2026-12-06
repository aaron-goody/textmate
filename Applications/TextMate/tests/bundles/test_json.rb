require_relative 'helper'
require 'tmpdir'

# Runs the JSON bundle’s commands the way TextMate does: the command text as
# an executable script, Bundle Support’s bin on PATH, TM_BUNDLED_RUBY set.
class TestJSONBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'JSON.tmbundle')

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

  def test_minify
    out, err, status = run_command('Minify Document.tmCommand', stdin: %{{\n  "a": [1, 2],\n  "b": "ü"\n}\n})
    assert status.success?, err
    assert_equal %{{"a":[1,2],"b":"ü"}}, out
  end

  def test_reformat_soft_tabs
    out, err, status = run_command('Reformat Document : Selection.tmCommand', stdin: %{{"a":[1],"b":{}}},
      env: { 'TM_SOFT_TABS' => 'YES', 'TM_TAB_SIZE' => '2' })
    assert status.success?, err
    assert_equal %{{\n  "a": [\n    1\n  ],\n  "b": {}\n}}, out
  end

  def test_reformat_hard_tabs
    out, err, status = run_command('Reformat Document : Selection.tmCommand', stdin: %{{"a":1}},
      env: { 'TM_SOFT_TABS' => 'NO', 'TM_TAB_SIZE' => '4' })
    assert status.success?, err
    assert_equal %{{\n\t"a": 1\n}}, out
  end

  def test_reformat_invalid_returns_input
    out, err, status = run_command('Reformat Document : Selection.tmCommand', stdin: '{oops', env: { 'TM_TAB_SIZE' => '2' })
    assert status.success?, err
    assert_equal '{oops', out
  end

  def test_validate
    skip 'python3 not available' unless system('python3', '-c', '', out: File::NULL, err: File::NULL)
    out, err, status = run_command('Validate Syntax.tmCommand', stdin: %{{"a": 1}})
    assert status.success?, err
    assert_equal "Valid JSON, no errors\n", out

    Dir.mktmpdir do |dir|
      log = File.join(dir, 'mate.log')
      mate = File.join(dir, 'mate')
      File.write(mate, "#!/bin/sh\necho \"$@\" >> '#{log}'\n")
      File.chmod(0755, mate)
      json = %{{\n"a": 1,\n}}
      # Where the error is reported depends on the Python version (3.13+ points at the trailing comma).
      line, column = IO.popen([ 'python3', '-c', "import json, sys\ntry: json.loads(sys.stdin.read())\nexcept json.JSONDecodeError as e: print(e.lineno, e.colno)" ], 'r+') { |io| io.write(json); io.close_write; io.read }.split.map(&:to_i)
      out, err, status = run_command('Validate Syntax.tmCommand', stdin: json, env: { 'TM_MATE' => mate, 'TM_FILEPATH' => File.join(dir, 'doc.json') })
      assert status.success?, err
      assert_match(/line #{line} column #{column}/, out)
      assert_equal "-l #{line}:1 #{File.join(dir, 'doc.json')}\n", File.read(log) # the command jumps to the line only
    end
  end
end
