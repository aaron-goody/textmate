require_relative 'helper'
require 'tmpdir'

# The apachectl commands need sudo and the keychain: only their library is
# loaded here.
class TestApacheBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Apache.tmbundle')

  def env_for (tmp)
    {
      'HOME'              => tmp,
      'TMPDIR'            => tmp,
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      'TM_THEME_PATH'     => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
      'BASH_ENV'          => BundleSupportTest.lib('bash_init.sh'),
      'TM_BASH_INIT'      => File.join(tmp, 'none'),
      'TM_DIRECTORY'      => tmp,
      'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      'LC_CTYPE'          => 'en_US.UTF-8',
      'RUBYLIB'           => BundleSupportTest.lib(''),
    }
  end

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
      out, err, status = Open3.capture3(env_for(tmp).merge(env), script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
      [ out.force_encoding('UTF-8'), err, status ]
    end
  end

  def documentation (word)
    Dir.mktmpdir do |manual|
      out, err, status = run_command('Documentation for Word / Selection', stdin: word, env: { 'TM_APACHE_MANUAL_URI' => manual })
      assert_equal 205, status.exitstatus, err
      assert_empty err
      [ out, manual ]
    end
  end

  def test_documentation_single_match
    out, manual = documentation("AddType\n")
    assert_includes out, "<meta http-equiv=\"refresh\" content=\"0; file://#{manual}/mod/mod_mime.html.en#addtype\">"
    assert_includes out, '<h1>Results for ‘AddType’</h1>'
  end

  def test_documentation_multiple_matches
    out, manual = documentation('addalt')
    assert_includes out, %Q{<li><a href='file://#{manual}/mod/mod_autoindex.html.en#addalt' title='mod &gt; mod_autoindex &gt; addalt'>AddAlt</a></li>}
    assert_includes out, 'AddAltByEncoding'
    refute_includes out, 'AddCharset'
  end

  def test_documentation_without_results
    out, = documentation('NoSuchDirective')
    assert_includes out, '<li>No results.</li>'
  end

  def test_documentation_without_word
    out, manual = documentation('')
    assert_includes out, 'Please specify a search term.'
    assert_includes out, "file://#{manual}/index.html.en"
  end

  def test_open_include_missing_file
    Dir.mktmpdir do |dir|
      conf = File.join(dir, 'httpd.conf')
      File.write(conf, "ServerRoot \"#{dir}\"\nInclude extra/*.conf\n")
      out, err, status = run_command('Open Include', stdin: "Include extra/*.conf\n", env: { 'TM_FILEPATH' => conf })
      assert_equal 206, status.exitstatus, err
      assert_empty out
      assert_equal 'Include file could not be located.', err
    end
  end

  def test_apache_mate
    Dir.mktmpdir do |dir|
      conf = File.join(dir, 'httpd.conf')
      File.write(conf, "# x\nServerRoot \"/usr/local/apache2\"\nListen 80\n")
      list = File.join(dir, 'directives.xml')
      File.write(list, '<ul><li><a href="a">&lt;Directory&gt;</a></li><li><a href="b">Listen</a></li></ul>')
      code = 'require ENV["TM_BUNDLE_SUPPORT"] + "/lib/apache_mate"; puts find_server_root; generate_definition_completions(ARGV[0])'
      out, err, status = Open3.capture3(env_for(dir).merge('TM_FILEPATH' => conf), RbConfig.ruby, '-w', '-e', code, list, unsetenv_others: true)
      assert status.success?, err
      assert_empty err
      assert_equal "/usr/local/apache2\n{ completions = ( 'Directory','Listen' ); }", out
    end
  end

  def test_apache_ctl_loads
    Dir.mktmpdir do |dir|
      code = 'require ENV["TM_BUNDLE_SUPPORT"] + "/lib/apache_ctl"; p ApacheCTL.public_instance_methods(false).sort'
      out, err, status = Open3.capture3(env_for(dir).merge('DIALOG' => '/usr/bin/false'), RbConfig.ruby, '-e', code, unsetenv_others: true)
      assert status.success?, err
      assert_equal "[:graceful, :password, :restart, :start, :stop]\n", out
    end
  end

  # The log path goes into a shell command line in Terminal.
  def test_tail_log_script
    path = File.join(BUNDLE, 'Support', 'lib', 'tail_log.applescript')
    assert_includes File.read(path), '"tail -f " & quoted form of LogPath'
    skip 'osacompile not found' unless File.executable?('/usr/bin/osacompile')
    Dir.mktmpdir do |tmp|
      out, status = Open3.capture2e('/usr/bin/osacompile', '-o', File.join(tmp, 'tail_log.scpt'), path)
      assert status.success?, out
    end
  end
end
