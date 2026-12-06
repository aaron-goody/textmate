require_relative 'helper'
require 'tmpdir'

# Runs the CSS bundle’s Ruby-based commands the way TextMate does. Insert
# Color needs the color picker, so it is only covered by the static checks.
class TestCSSBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'CSS.tmbundle')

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

  def test_validate_selected_css
    out, err, status = run_command('Validate Selected CSS.plist', stdin: %{<style>a { color: red; } /* ü */</style>})
    assert status.success?, err
    assert_equal %{<html><head><meta http-equiv="Refresh" content="0; URL=https://jigsaw.w3.org/css-validator/validator?warning=1&profile=none&usermedium=all&text=} +
      %{a+%7b+color%3a+red%3b+%7d+%2f%2a+%c3%bc+%2a%2f#errors"></head><body></body></html>\n}, out
  end

  def test_documentation_for_property
    out, err, status = run_command('Documentation for Property.plist',
      env: { 'TM_CURRENT_LINE' => "  z-index: 1;", 'TM_CURRENT_WORD' => 'index' })
    assert status.success?, err
    assert_equal "<meta http-equiv='Refresh' content='0;URL=http://www.w3.org/TR/CSS21/visuren.html#propdef-z-index'>\n", out
  end

  def test_preview
    # Selection as TextMate sends it with inputFormat = xml (scopes as tags).
    xml = '<meta.selector.css><entity.name.tag.css>body</entity.name.tag.css> ' \
          '<entity.other.attribute-name.class.css>.note</entity.other.attribute-name.class.css></meta.selector.css> ' \
          '<meta.property-list.css>{ color: red; }</meta.property-list.css>'
    out, err, status = run_command('Preview.plist', stdin: xml, env: { 'TM_TAB_SIZE' => '4', 'TM_FILENAME' => 'x.css' })
    assert status.success?, err
    assert_includes out, '<title>CSS Preview for x.css</title>'
    assert_includes out, '.__body_wrap .note { color: red; }'
    assert_includes out, %{<div class="__rule_selector">body .note <a class="__view_link"}
    assert_includes out, %{<div class="__body_wrap"><div><div><span class="note">Generated preview for CSS selector body .note.</span></div></div></div>}
  end
end
