require_relative 'helper'
require 'tmpdir'

class TestTextBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Text.tmbundle')

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  # A stub $DIALOG answers string requests with env['STUB_STRING']; a stub
  # $TM_MATE writes its stdin to «tmp»/mate.out. Returns out, err, status,
  # and what mate received.
  def run_command (name, stdin: '', env: {})
    path = Dir.glob(File.join(BUNDLE, 'Commands', '*')).find { |p| OSX::PropertyList.load(File.binread(p))['name'] == name } or flunk "no command named #{name}"
    code = OSX::PropertyList.load(File.binread(path))['command']
    code = "#!/bin/bash\n#{code}" unless code.start_with?('#!')
    Dir.mktmpdir do |tmp|
      script = File.join(tmp, 'command')
      File.write(script, code)
      File.chmod(0755, script)
      File.write(File.join(tmp, 'dialog'), <<~'SH')
        #!/bin/sh
        case "$1 $2" in
          "nib --load")  printf 1 ;;
          "nib --modal") printf '<plist version="1.0"><dict><key>eventInfo</key><dict><key>returnArgument</key><string>%s</string></dict></dict></plist>' "$STUB_STRING" ;;
          *)             echo "unexpected dialog call: $*" >&2; exit 1 ;;
        esac
      SH
      File.write(File.join(tmp, 'mate'), "#!/bin/sh\n[ \"$*\" = -a ] || exit 1\ncat > \"$(dirname \"$0\")/mate.out\"\n")
      File.chmod(0755, File.join(tmp, 'dialog'), File.join(tmp, 'mate'))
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
        'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        'LC_CTYPE'          => 'en_US.UTF-8',
        'RUBYLIB'           => BundleSupportTest.lib(''),
      }.merge(env)
      out, err, status = Open3.capture3(full_env, script, stdin_data: stdin, chdir: tmp, unsetenv_others: true)
      mate = File.exist?(File.join(tmp, 'mate.out')) ? File.read(File.join(tmp, 'mate.out')) : nil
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

  def test_line_filters
    assert_command "a\nB\nc\n", 'Sort Document / Selection Ascending', "c\nB\na\n"
    assert_command "c\nB\na\n", 'Sort Document / Selection Descending', "a\nc\nB\n"
    assert_command "a\nb\n", 'Remove Duplicates in Document / Selection', "a\nb\na\n"
    assert_command "a\nb\n", 'Remove Trailing Spaces in Document / Selection', "a \t\nb\n"
  end
end
