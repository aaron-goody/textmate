require_relative 'helper'
require 'tmpdir'
require 'shellwords'

# Diff bundle: Diff Selected Files (Support/diff.rb), run the way TextMate runs it.
class TestDiffBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Diff.tmbundle')

  def run_command (selected)
    code = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', 'Diff Selected Files.plist')))['command']
    env = {
      'TM_SUPPORT_PATH'    => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT'  => File.join(BUNDLE, 'Support'),
      'TM_BUNDLED_RUBY'    => RbConfig.ruby,
      'TM_SELECTED_FILES'  => selected.map { |path| "'" + path.gsub("'", %q{'\\\\''}) + "'" }.join(' '),
      'PATH'               => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}",
    }
    Dir.mktmpdir do |dir|
      script = File.join(dir, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      Open3.capture3(env, script)
    end
  end

  def test_diff_selected_files
    Dir.mktmpdir do |dir|
      old = File.join(dir, "it's old.txt")
      new = File.join(dir, 'new ü.txt')
      File.write(old, "one\ntwo <b>\nthree & four\n")
      File.write(new, "one\n2\nthree & four\nfive")
      out, err, status = run_command([ old, new ])
      assert status.success?, err
      assert_empty err
      out.force_encoding('UTF-8')

      old_url = "file://#{dir}/it%27s%20old.txt"
      new_url = "file://#{dir}/new%20%C3%BC.txt"
      assert_includes out, %Q{<link rel="stylesheet" type="text/css" href="file://#{BUNDLE}/Support/diff.css" />}
      assert_includes out, %Q{<a href="txmt://open?url=#{old_url}"><span class="old">-- #{old}\t}
      assert_includes out, %Q{<a href="txmt://open?url=#{new_url}"><span class="new">++ #{new}\t}
      body = out[/<hr>(.*)<\/tt>/, 1]
      assert_equal [
        %Q{<a href="txmt://open?url=#{new_url}&amp;line=1"><span class="both"> one</span></a>},
        %Q{<a href="txmt://open?url=#{old_url}&amp;line=2"><span class="old">two &lt;b&gt;</span></a>},
        %Q{<a href="txmt://open?url=#{new_url}&amp;line=2"><span class="new">2</span></a>},
        %Q{<a href="txmt://open?url=#{new_url}&amp;line=3"><span class="both"> three &amp; four</span></a>},
        %Q{<a href="txmt://open?url=#{new_url}&amp;line=4"><span class="new">five</span></a>},
      ], body.split('<br>')
      assert out.end_with?("</tt></body></html>\n")
    end
  end

  def test_identical_files
    Dir.mktmpdir do |dir|
      a, b = File.join(dir, 'a'), File.join(dir, 'b')
      File.write(a, "same\n")
      File.write(b, "same\n")
      out, err, status = run_command([ a, b ])
      assert status.success?, err
      assert_includes out, "Files #{a} and #{b} are identical"
    end
  end

  def test_needs_two_files
    out, _err, status = run_command([ '/tmp/a' ])
    assert_equal 206, status.exitstatus # show as tool tip
    assert_includes out, 'exactly two files'
  end
end
