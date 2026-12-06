require_relative 'helper'
require 'tmpdir'

# The lookup commands need the network (Google, Wikipedia) and are only
# compiled by test_ruby_sources.rb; Open RFC/Issue Link call /usr/bin/open,
# so only their error paths are run here.
class TestHyperlinkHelperBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Hyperlink Helper.tmbundle')
  HTML_LINK_FORMAT = '<a href="<%= e_sn url %>"<%= " title=\"\${1:#{e_sn title}}\"" unless title.nil? %>><%= e_sn input %></a>'

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  # `pbpaste` is stubbed to print env['CLIPBOARD'].
  def run_command (name, stdin: '', env: {})
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      FileUtils.mkdir(File.join(tmp, 'bin'))
      File.write(File.join(tmp, 'bin', 'pbpaste'), "#!/bin/sh\nprintf '%s' \"$CLIPBOARD\"\n")
      File.chmod(0755, File.join(tmp, 'bin', 'pbpaste'))
      full_env = {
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
        'TM_LINK_FORMAT'    => HTML_LINK_FORMAT,
      }.merge(env)
      Open3.capture3(full_env, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
    end
  end

  def wrap (selection, clipboard)
    out, err, status = run_command('Wrap Word / Selection as Link', stdin: selection, env: { 'CLIPBOARD' => clipboard })
    assert status.success?, err
    assert_empty err
    out.force_encoding('UTF-8')
  end

  def test_wrap_as_link
    assert_equal '<a href="mailto:&#x61;&#x40;&#x62;&#x2E;&#x63;&#x6F;">Mail ünï</a>', wrap('Mail ünï', "a@b.co\n")
    assert_equal '<a href="ftp://example.org/a?b=1&amp;c=2">x</a>', wrap('x', 'ftp://example.org/a?b=1&c=2')
    assert_equal '<a href="file.txt">x</a>', wrap('x', 'file.txt')
    assert_equal '<a href="http://example.com/">x</a>', wrap('x', 'two words')
    assert_equal '<a href="\$HOME">x</a>', wrap('x', '$HOME')
  end

  def test_open_rfc_link_rejects_other_text
    _, err, status = run_command('Open RFC Link', stdin: 'not a link')
    refute status.success?
    assert_match(/Not an RFC link: ‘not a link’/, err.force_encoding('UTF-8'))
  end

  def test_open_issue_link_errors
    _, err, status = run_command('Open Issue Link', stdin: 'issue://42')
    refute status.success?
    assert_match(/TM_ISSUE_URL variable is unset/, err)

    _, err, status = run_command('Open Issue Link', stdin: 'nope', env: { 'TM_ISSUE_URL' => 'https://example.com/%s' })
    refute status.success?
    assert_match(/Not an issue link/, err)
  end
end
