require_relative 'password_crypt_helper'
require 'tmpdir'

class TestTextBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Text.tmbundle')

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  # A stub $DIALOG answers string requests with env['STUB_STRING'], or with
  # the strings in answers (one per request, the last one repeated); a stub
  # $TM_MATE writes its stdin to «tmp»/mate.out. Stub dialog and openssl log
  # their argv and environment to «tmp»/spawned.log; with a block, tmp is
  # yielded after the command ran. Returns out, err, status, and what mate
  # received.
  def run_command (name, stdin: '', env: {}, answers: nil)
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      File.write(File.join(tmp, 'answers'), answers.join("\n") + "\n") if answers
      File.write(File.join(tmp, 'dialog'), PasswordCryptTest::DIALOG)
      File.write(File.join(tmp, 'mate'), "#!/bin/sh\n[ \"$*\" = -a ] || exit 1\ncat > \"$(dirname \"$0\")/mate.out\"\n")
      FileUtils.mkdir_p(File.join(tmp, 'bin'))
      File.write(File.join(tmp, 'bin', 'openssl'), PasswordCryptTest::OPENSSL)
      File.chmod(0755, File.join(tmp, 'dialog'), File.join(tmp, 'mate'), File.join(tmp, 'bin', 'openssl'))
      full_env = {
        'HOME'              => tmp,
        'TMPDIR'            => tmp,
        'DIALOG'            => File.join(tmp, 'dialog'),
        'TM_MATE'           => File.join(tmp, 'mate'),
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
      out, err, status = Open3.capture3(full_env, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
      mate = File.exist?(File.join(tmp, 'mate.out')) ? File.read(File.join(tmp, 'mate.out')) : nil
      yield tmp if block_given?
      [ out.force_encoding('UTF-8'), err, status, mate ]
    end
  end

  def assert_command (expected, name, input, env: {}, exit_code: 0)
    out, err, status = run_command(name, stdin: input, env: env)
    assert_equal exit_code, status.exitstatus, "#{name} failed: #{err}"
    assert_empty err
    assert_equal expected, out
  end

  def test_hex_conversions
    assert_command '0x41 0xe9 0x2603 0x1f600', 'Convert Character / Selection to Hex', 'Aé☃😀'
    assert_command 'Aé☃😀', 'Convert Hex / Selection to Character', '0x41 e9 0x2603 0x1f600'
  end

  def test_convert_to_ascii
    name = 'Transliterate Word / Selection to ASCII'
    assert_command %{cafe "quoted" 'single' - naive -- ... AEsir Oslo o ss SS oe OE Lodz d D th TH}, name,
      %{café “quoted” ‘single’ – naïve — … Æsir Øslo ø ß ẞ œ Œ Łódź đ Đ þ Þ}
    assert_command "fi 1/2 x2 TM Angstrom EUR (C) * \tI\n", name, "ﬁ ½ x² ™ Ångström € © • \tİ\n"
    assert_command 'Nguyen Thi Minh Khai, Dvorak, Sao Paulo ', name, 'Nguyễn Thị Minh Khai, Dvořák, São Paulo 😀'
    assert_command 'plain ASCII stays as is: ~`!@#$%^&*()', name, 'plain ASCII stays as is: ~`!@#$%^&*()'
    assert_command '', name, '日本語'
  end

  def test_speak
    # Text that the old `say \`echo …\`` glob-expanded, split and took for options.
    text = "* -v Bad $HOME `date`\nline 2\n"
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'say'), "#!/bin/sh\nprintf '%s|' \"$@\" > '#{dir}/say.args'\ncat > '#{dir}/say.in'\nmv '#{dir}/say.in' '#{dir}/said'\n")
      File.chmod(0755, File.join(dir, 'say'))
      _, err, status, = run_command('Speak Document / Selection', stdin: text, env: { 'PATH' => "#{dir}:/usr/bin:/bin" })
      assert status.success?, err
      assert_empty err
      50.times { File.exist?(File.join(dir, 'said')) ? break : sleep(0.1) }
      assert_equal text, File.read(File.join(dir, 'said'))
      assert_equal '-f|-|', File.read(File.join(dir, 'say.args'))
    end
  end

  def test_duplicate_line
    # TM_LINE_INDEX is a byte offset; the caret here is after “é”.
    assert_command "ü\nabcé", 'Duplicate Line / Selection', '', exit_code: 203,
      env: { 'TM_CURRENT_LINE' => 'abcéü', 'TM_LINE_INDEX' => 'abcé'.bytesize.to_s }
    assert_command 'x\$y${0:x\$y}','Duplicate Line / Selection', '', exit_code: 204,
      env: { 'TM_SELECTED_TEXT' => 'x$y' }
  end

  def test_word_count
    out, err, status = run_command('Statistics for Document / Selection (Word Count)', stdin: "one two\nthree ünï\n" + "x " * 1233)
    assert status.success?, err
    assert_empty err
    figure, thin = [ 0x2007 ].pack('U'), [ 0x2009 ].pack('U')
    assert_equal [ " #{figure}#{figure}#{figure}#{thin}3 lines\n", " 1#{thin}237 words\n", " 2#{thin}484 characters\n" ], out.lines
  end

  def test_copy_matching_lines
    input = "apple\nbanana\ncherry ünï\n"
    assert_command "banana\ncherry ünï\n", 'Copy Matching Lines into New Document', input, env: { 'STUB_STRING' => 'an|ün' }
    assert_command "apple\n", 'Copy Non-Matching Lines into New Document', input, env: { 'STUB_STRING' => 'an|ün' }
    _, _, status = run_command('Copy Matching Lines into New Document', stdin: input, env: { 'STUB_STRING' => '' })
    assert_equal 200, status.exitstatus
  end

  def test_distill
    out, err, status, mate = run_command('Distill Document / Selection', stdin: "a1\nb\nc2\n", env: { 'STUB_STRING' => '\d' })
    assert status.success?, err
    assert_equal "b\n", out
    assert_equal "a1\nc2\n", mate
  end

  def test_aes_encrypt_then_decrypt
    encrypted, err, status = run_command('AES Encrypt Document / Selection With Password…', stdin: "secret ünï\n", env: { 'STUB_STRING' => 'my pass' })
    assert status.success?, err
    assert_match(/\AU2FsdGVk/, encrypted) # base64 of “Salted”

    plain, err, status = run_command('AES Decrypt Document / Selection With Password…', stdin: encrypted, env: { 'STUB_STRING' => 'my pass' })
    assert status.success?, err
    assert_equal "secret ünï\n", plain
  end

  ENCRYPT = 'AES Encrypt Document / Selection With Password…'
  DECRYPT = 'AES Decrypt Document / Selection With Password…'

  def test_aes_output_format
    encrypted, err, status = run_command(ENCRYPT, stdin: 'x' * 200, env: { 'STUB_STRING' => 'pw' })
    assert status.success?, err
    lines = encrypted.split("\n")
    assert encrypted.end_with?("\n")
    assert lines[0...-1].all? { |l| l.size == 64 }, 'expected 64 character lines like openssl -a'
    refute_equal encrypted, run_command(ENCRYPT, stdin: 'x' * 200, env: { 'STUB_STRING' => 'pw' })[0], 'expected a random salt'
  end

  def test_aes_decrypts_with_openssl
    encrypted, err, status = run_command(ENCRYPT, stdin: "for openssl ünï\n" * 10, env: { 'STUB_STRING' => 'pa$$ wörd' })
    assert status.success?, err
    binaries = PasswordCryptTest.openssl_binaries
    skip 'no openssl binary found' if binaries.empty?
    binaries.each do |openssl|
      plain, err, status = PasswordCryptTest.openssl_decrypt(openssl, encrypted, 'pa$$ wörd', base64: true)
      assert status.success?, "#{openssl}: #{err}"
      assert_equal "for openssl ünï\n" * 10, plain.force_encoding('UTF-8'), openssl
    end
  end

  def test_aes_decrypt_legacy
    assert_command "legacy ünï\n", DECRYPT, PasswordCryptTest::LEGACY_MD5_BASE64, env: { 'STUB_STRING' => PasswordCryptTest::LEGACY_PASSWORD }
    assert_command "legacy sha256\n", DECRYPT, PasswordCryptTest::LEGACY_SHA_BASE64, env: { 'STUB_STRING' => PasswordCryptTest::LEGACY_PASSWORD }
    # Selections may carry surrounding whitespace.
    assert_command "legacy ünï\n", DECRYPT, "  #{PasswordCryptTest::LEGACY_MD5_BASE64}\n", env: { 'STUB_STRING' => PasswordCryptTest::LEGACY_PASSWORD }
  end

  def test_aes_wrong_password
    encrypted, = run_command(ENCRYPT, stdin: "text\n", env: { 'STUB_STRING' => 'right' })
    [ encrypted, PasswordCryptTest::LEGACY_MD5_BASE64 ].each do |input|
      out, err, status = run_command(DECRYPT, stdin: input, env: { 'STUB_STRING' => 'wrong' })
      assert_equal 206, status.exitstatus
      assert_empty out
      assert_match(/Wrong password/, err)
      refute_includes err, 'wrong'
    end

    out, err, status = run_command(DECRYPT, stdin: "not encrypted\n", env: { 'STUB_STRING' => 'pw' })
    assert_equal 206, status.exitstatus
    assert_empty out
    refute_empty err
  end

  def test_aes_password_handling
    out, err, status = run_command(ENCRYPT, stdin: 'text', answers: [ 'one', 'two' ])
    assert_equal 206, status.exitstatus
    assert_empty out
    assert_match(/mismatch/, err)

    _, _, status = run_command(ENCRYPT, stdin: 'text', answers: [ '' ])
    assert_equal 200, status.exitstatus
    _, _, status = run_command(DECRYPT, stdin: PasswordCryptTest::LEGACY_MD5_BASE64, answers: [ '' ])
    assert_equal 200, status.exitstatus
  end

  def test_aes_password_not_leaked
    password = 'Leak-Canary-7f3a'
    encrypted = nil
    [ [ ENCRYPT, "text\n" ], [ DECRYPT, nil ], [ DECRYPT, PasswordCryptTest::LEGACY_MD5_BASE64 ], [ DECRYPT, "garbage\n" ] ].each do |name, input|
      out, err, = run_command(name, stdin: input || encrypted, answers: [ password ]) do |tmp|
        assert File.exist?(File.join(tmp, 'spawned.log')), 'the stub dialog should have been used'
        refute_match %r{/bin/openssl\b}, File.read(File.join(tmp, 'spawned.log')), 'openssl CLI must not be used'
        assert_empty PasswordCryptTest.files_containing(tmp, password), "#{name}: password in argv, environment or a file"
      end
      encrypted ||= out
      refute_includes out, password
      refute_includes err, password
    end
  end

  def test_line_filters
    assert_command "a\nB\nc\n", 'Sort Document / Selection Ascending', "c\nB\na\n"
    assert_command "c\nB\na\n", 'Sort Document / Selection Descending', "a\nc\nB\n"
    assert_command "a\nb\n", 'Remove Duplicates in Document / Selection', "a\nb\na\n"
    assert_command "a\nb\n", 'Remove Trailing Spaces in Document / Selection', "a \t\nb\n"
    assert_command "a b\n\tc\nü\xFF\nlast", 'Remove Trailing Spaces in Document / Selection', "a b  \n\tc\t\nü\xFF \nlast \t"
  end

  # Control characters (C0 except tab and newline, DEL, and UTF-8 encoded C1) go; other bytes stay.
  def test_remove_unprintable_characters
    out, err, status = run_command('Remove Unprintable Characters in Document / Selection', stdin: "a\0b\r\n\tc\e[1m\x7F ü\u0085€\xFF\n".b)
    assert status.success?, err
    assert_empty err
    assert_equal "ab\n\tc[1m ü€\xFF\n".b, out.b
  end

  # The openssl enc format has no MAC: some wrong passwords pass the padding
  # check and yield garbage. Find such a password for a legacy (MD5) file and
  # make sure it is still rejected instead of returning the garbage.
  def test_wrong_password_with_valid_padding_is_rejected
    require "#{BundleSupportTest::SUPPORT}/lib/password_crypt.rb"
    data = PasswordCryptTest::LEGACY_MD5_BINARY
    salt, body = data.byteslice(8, 8), data.byteslice(16..)
    wrong = (1..20_000).lazy.map { |i| "wrong #{i}" }.find do |password|
      cipher = OpenSSL::Cipher.new('aes-128-cbc').decrypt
      cipher.pkcs5_keyivgen(password, salt, 1, 'MD5')
      (cipher.update(body) + cipher.final rescue nil)
    end
    refute_nil wrong, 'no password with valid padding found'
    assert_raises(PasswordCrypt::WrongPassword) { PasswordCrypt.decrypt(data, wrong) }
  end
end
