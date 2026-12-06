require_relative 'helper'
require 'tmpdir'

# Runs the XML bundle’s Ruby-based commands the way TextMate does.
class TestXMLBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'XML.tmbundle')

  def run_command (file, stdin: '', env: {})
    item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))
    Dir.mktmpdir do |dir|
      script = File.join(dir, 'command')
      code = item['command']
      code = "#!/bin/bash\n. \"$TM_SUPPORT_PATH/lib/bash_init.sh\"\n#{code}" unless code.start_with?('#!')
      File.write(script, code)
      File.chmod(0755, script)
      env = {
        'PATH'              => "#{File.join(BundleSupportTest::SUPPORT, 'bin')}:#{ENV['PATH']}",
        'TM_BUNDLED_RUBY'   => RbConfig.ruby,
        'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      }.merge(env)
      Open3.capture3(env, script, stdin_data: stdin, chdir: dir)
    end
  end

  def test_create_xsl_generator
    out, err, status = run_command('Create XSL Generator for Selection.plist', stdin: %{<a x="1"><b>hi &amp; bye</b></a>})
    assert status.success?, err
    assert_equal %{<xsl:element name='a'><xsl:attribute name='x'>1</xsl:attribute><xsl:element name='b'>hi &amp; bye</xsl:element></xsl:element>}, out
  end

  def test_tidy_soft_tabs
    skip 'xmllint not available' unless system('xmllint', '--version', out: File::NULL, err: File::NULL)
    out, err, status = run_command('Tidy XML.plist', stdin: %{<a><b/></a>}, env: { 'TM_SOFT_TABS' => 'YES', 'TM_TAB_SIZE' => '3' })
    assert status.success?, err
    assert_equal %{<?xml version="1.0"?>\n<a>\n   <b/>\n</a>\n}, out
  end
end
