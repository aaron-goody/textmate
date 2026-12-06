require_relative 'helper'

# Shell functions bash_init.sh gives to commands without a shebang.
class TestBashInit < Minitest::Test
  def bash (script, stdin: '')
    out, err, status = Open3.capture3({ 'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT, 'TM_BUNDLED_RUBY' => RbConfig.ruby }, '/bin/bash', '-c', %Q{. "$TM_SUPPORT_PATH/lib/bash_init.sh"; #{script}}, stdin_data: stdin)
    assert status.success?, err
    assert_empty err
    out
  end

  # |pre: show text as is in HTML output, one line per line (bytes that are not UTF-8 pass through).
  def test_pre
    assert_equal %Q{<pre style="word-wrap: break-word;">a &lt;b&gt; &amp; c<br>\xFF<br><br>last</pre>\n}.b, bash('pre', stdin: "a <b> & c\n\xFF\n\nlast".b).b
    assert_equal %Q{<pre style="word-wrap: break-word;"></pre>\n}, bash('pre')
  end
end
