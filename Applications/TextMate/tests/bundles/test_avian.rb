require_relative 'password_crypt_helper'
require 'tmpdir'
require 'shellwords'

class TestAvianBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Avian.tmbundle')

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  # A stub $DIALOG answers string requests with env['STUB_STRING'], or with
  # the strings in answers (one per request, the last one repeated). Stub
  # dialog and openssl log their argv and environment to «tmp»/spawned.log;
  # with a block, tmp is yielded after the command ran.
  def run_command (name, stdin: '', env: {}, answers: nil)
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      File.write(File.join(tmp, 'answers'), answers.join("\n") + "\n") if answers
      dialog = File.join(tmp, 'dialog')
      File.write(dialog, PasswordCryptTest::DIALOG)
      FileUtils.mkdir_p(File.join(tmp, 'bin'))
      File.write(File.join(tmp, 'bin', 'openssl'), PasswordCryptTest::OPENSSL)
      File.chmod(0755, dialog, File.join(tmp, 'bin', 'openssl'))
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
        'PATH'              => "#{tmp}/bin:#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        'LC_CTYPE'          => 'en_US.UTF-8',
        'RUBYLIB'           => BundleSupportTest.lib(''),
      }.merge(env)
      res = Open3.capture3(full_env, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
      yield tmp if block_given?
      res
    end
  end

  def test_encrypt_then_decrypt
    secret, err, status = run_command('Encrypt on Save', stdin: "Top secret ünïcødé\n", env: { 'STUB_STRING' => 'pa$$ word' })
    assert status.success?, err
    assert_empty err
    assert secret.b.start_with?('Salted__'), 'expected openssl’s format'

    plain, err, status = run_command('Decrypt (Auto-detect)', stdin: secret, env: { 'STUB_STRING' => 'pa$$ word' })
    assert status.success?, err
    assert_empty err
    assert_equal "Top secret ünïcødé\n", plain.force_encoding('UTF-8')
  end

  def test_encrypt_is_salted
    one, = run_command('Encrypt on Save', stdin: 'same', env: { 'STUB_STRING' => 'pw' })
    two, = run_command('Encrypt on Save', stdin: 'same', env: { 'STUB_STRING' => 'pw' })
    refute_equal one, two
  end

  def test_encrypted_file_decrypts_with_openssl
    secret, err, status = run_command('Encrypt on Save', stdin: "for openssl ünï\n", env: { 'STUB_STRING' => 'pa$$ word' })
    assert status.success?, err
    binaries = PasswordCryptTest.openssl_binaries
    skip 'no openssl binary found' if binaries.empty?
    binaries.each do |openssl|
      plain, err, status = PasswordCryptTest.openssl_decrypt(openssl, secret, 'pa$$ word')
      assert status.success?, "#{openssl}: #{err}"
      assert_equal "for openssl ünï\n", plain.force_encoding('UTF-8'), openssl
    end
  end

  def test_encrypt_requires_matching_passwords
    out, err, status = run_command('Encrypt on Save', stdin: 'text', answers: [ 'one', 'two' ])
    refute status.success?
    assert_empty out
    assert_match(/mismatch/, err)

    out, err, status = run_command('Encrypt on Save', stdin: 'text', answers: [ '' ])
    refute status.success?
    assert_empty out
    assert_match(/No password/, err)
  end

  def test_decrypt_legacy_file
    plain, err, status = run_command('Decrypt (Auto-detect)', stdin: PasswordCryptTest::LEGACY_MD5_BINARY, env: { 'STUB_STRING' => PasswordCryptTest::LEGACY_PASSWORD })
    assert status.success?, err
    assert_equal "Avian legacy ünï\n", plain.force_encoding('UTF-8')
  end

  def test_decrypt_wrong_password
    secret, = run_command('Encrypt on Save', stdin: "text\n", env: { 'STUB_STRING' => 'right' })

    out, err, status = run_command('Decrypt (Auto-detect)', stdin: secret, answers: [ 'wrong' ]) do |tmp|
      assert_equal '3', File.read(File.join(tmp, 'count')).strip, 'expected three attempts'
    end
    refute status.success?
    assert_empty out
    assert_match(/Wrong password/, err)
    refute_includes err, 'wrong'

    plain, err, status = run_command('Decrypt (Auto-detect)', stdin: secret, answers: [ 'wrong', 'right' ])
    assert status.success?, err
    assert_equal "text\n", plain
  end

  def test_password_not_leaked
    password = 'Leak-Canary-7f3a'
    secret = nil
    [ [ 'Encrypt on Save', "text\n" ], [ 'Decrypt (Auto-detect)', nil ], [ 'Decrypt (Auto-detect)', 'Salted__' + "\0" * 24 ] ].each do |name, input|
      out, err, = run_command(name, stdin: input || secret, answers: [ password ]) do |tmp|
        assert File.exist?(File.join(tmp, 'spawned.log')), 'the stub dialog should have been used'
        refute_match %r{/bin/openssl\b}, File.read(File.join(tmp, 'spawned.log')), 'openssl CLI must not be used'
        assert_empty PasswordCryptTest.files_containing(tmp, password), "#{name}: password in argv, environment or a file"
      end
      secret ||= out
      refute_includes out.b, password.b
      refute_includes err, password
    end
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
