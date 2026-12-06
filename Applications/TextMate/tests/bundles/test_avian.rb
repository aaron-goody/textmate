require_relative 'helper'
require 'tmpdir'
require 'shellwords'

class TestAvianBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Avian.tmbundle')

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  # A stub $DIALOG answers string requests with env['STUB_STRING'].
  def run_command (name, stdin: '', env: {})
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      dialog = File.join(tmp, 'dialog')
      File.write(dialog, <<~'SH')
        #!/bin/sh
        case "$1 $2" in
          "nib --load")  printf 1 ;;
          "nib --modal") printf '<plist version="1.0"><dict><key>eventInfo</key><dict><key>returnArgument</key><string>%s</string></dict></dict></plist>' "$STUB_STRING" ;;
          *)             echo "unexpected dialog call: $*" >&2; exit 1 ;;
        esac
      SH
      File.chmod(0755, dialog)
      full_env = {
        'HOME'              => tmp,
        'TMPDIR'            => tmp,
        'DIALOG'            => dialog,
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
      Open3.capture3(full_env, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
    end
  end

  def test_encrypt_then_decrypt
    secret, err, status = run_command('Encrypt on Save', stdin: "Top secret ünïcødé\n", env: { 'STUB_STRING' => 'pa$$ word' })
    assert status.success?, err
    assert_empty err
    assert secret.b.start_with?('Salted__'), 'expected openssl output'

    plain, err, status = run_command('Decrypt (Auto-detect)', stdin: secret, env: { 'STUB_STRING' => 'pa$$ word' })
    assert status.success?, err
    assert_empty err
    assert_equal "Top secret ünïcødé\n", plain.force_encoding('UTF-8')
  end

  def test_compress_selected_items
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, 'a b', 'sub'))
      FileUtils.mkdir_p(File.join(dir, 'c'))
      File.write(File.join(dir, 'a b', 'sub', 'one.txt'), 'one')
      File.write(File.join(dir, 'c', 'two.txt'), 'two')
      files = [ File.join(dir, 'a b', 'sub', 'one.txt'), File.join(dir, 'c', 'two.txt') ]

      2.times do
        _, err, status = run_command('Compress Selected Items', env: { 'TM_SELECTED_FILES' => files.shelljoin })
        assert status.success?, err
        assert_empty err
      end

      assert File.exist?(File.join(dir, 'Archive.tbz'))
      assert File.exist?(File.join(dir, 'Archive 2.tbz')), 'second run must not overwrite the first archive'
      listing = IO.popen([ 'tar', '-tjf', File.join(dir, 'Archive.tbz') ], &:read)
      assert_equal [ 'a b/sub/one.txt', 'c/two.txt' ], listing.split("\n").sort
    end
  end

  def test_compress_requires_selection
    _, err, status = run_command('Compress Selected Items')
    refute status.success?
    assert_match(/Select one or more items/, err)
  end

  def test_show_images
    out, err, status = run_command('Show Images', env: { 'TM_SELECTED_FILES' => [ '/tmp/a b.png', '/tmp/c.png' ].shelljoin })
    assert status.success?, err
    assert_includes out, '<title>Selected Images</title>'
    assert_includes out, "<img src='file:///tmp/a%20b.png'>"
    assert_includes out, "<img src='file:///tmp/c.png'>"

    out, = run_command('Show Images', env: { 'TM_SELECTED_FILES' => [ '/tmp/x.png' ].shelljoin })
    assert_includes out, '<title>x.png</title>'
  end
end
