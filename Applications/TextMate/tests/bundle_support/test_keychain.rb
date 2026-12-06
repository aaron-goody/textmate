require_relative 'helper'
require 'tmpdir'
require BundleSupportTest.lib('osx/keychain')

# OSX::Keychain shells out to security(1). These tests never touch a real
# keychain: security_path points at a fake that records its arguments and
# replies with canned output.
class TestKeychain < Minitest::Test
  FAKE = <<~'SH'
    #!/bin/sh
    for arg in "$@"; do printf '%s\0' "$arg"; done > "$FAKE_SECURITY_LOG"
    printf '%s' "$FAKE_SECURITY_STDOUT"
    printf '%s' "$FAKE_SECURITY_STDERR" >&2
    exit "${FAKE_SECURITY_STATUS:-0}"
  SH

  ENV_KEYS = %w[ FAKE_SECURITY_LOG FAKE_SECURITY_STDOUT FAKE_SECURITY_STDERR FAKE_SECURITY_STATUS ]

  ATTRIBUTES = <<~OUT
    keychain: "/Users/someone/Library/Keychains/login.keychain-db"
    version: 512
    class: "inet"
    attributes:
        "acct"<blob>="joe"
        "ptcl"<uint32>="mysq"
        "srvr"<blob>="db.example.com"
  OUT

  def setup
    @dir = Dir.mktmpdir('fake-security')
    @fake = File.join(@dir, 'security')
    File.write(@fake, FAKE)
    File.chmod(0o755, @fake)
    @log = File.join(@dir, 'argv')
    @saved_env = ENV.to_h.slice(*ENV_KEYS)
    ENV['FAKE_SECURITY_LOG'] = @log
    @saved_path = OSX::Keychain.security_path
    OSX::Keychain.security_path = @fake
  end

  def teardown
    OSX::Keychain.security_path = @saved_path
    ENV_KEYS.each { |key| ENV[key] = @saved_env[key] }
    FileUtils.rm_rf(@dir)
  end

  def reply (stdout: '', stderr: '', status: 0)
    ENV['FAKE_SECURITY_STDOUT'] = stdout
    ENV['FAKE_SECURITY_STDERR'] = stderr
    ENV['FAKE_SECURITY_STATUS'] = status.to_s
  end

  def argv
    File.binread(@log).split("\0").map { |arg| arg.force_encoding(Encoding::UTF_8) }
  end

  def query (**extra)
    { account: 'joe', server: 'db.example.com', protocol: 'mysq' }.merge(extra)
  end

  def test_default_security_path
    assert_equal '/usr/bin/security', @saved_path
  end

  # =========================
  # = internet_password_for =
  # =========================

  def test_find_password
    reply(stdout: ATTRIBUTES, stderr: %{password: "s3cret"\n})
    assert_equal 's3cret', OSX::Keychain.internet_password_for(query)
    assert_equal %w[ find-internet-password -a joe -s db.example.com -r mysq -g ], argv
  end

  def test_find_with_optional_attributes
    reply(stderr: %{password: "pw"\n})
    OSX::Keychain::internet_password_for(query(auth: 'form', port: '5432', path: '/x y', protocol: :pgsq))
    assert_equal [ 'find-internet-password', '-a', 'joe', '-s', 'db.example.com', '-r', 'pgsq', '-t', 'form', '-P', '5432', '-p', '/x y', '-g' ], argv
  end

  def test_find_ignores_zero_port_and_empty_path
    reply(stderr: %{password: "pw"\n})
    OSX::Keychain.internet_password_for(query(port: 0, path: ''))
    assert_equal %w[ find-internet-password -a joe -s db.example.com -r mysq -g ], argv
  end

  def test_find_pads_four_char_codes
    reply(stderr: %{password: "pw"\n})
    OSX::Keychain.internet_password_for(query(protocol: OSX::Keychain::ProtocolType::FTP))
    assert_includes argv.each_cons(2).to_a, [ '-r', 'ftp ' ]
    OSX::Keychain.internet_password_for(query(protocol: 'ftp'))
    assert_includes argv.each_cons(2).to_a, [ '-r', 'ftp ' ]
  end

  def test_find_not_found_returns_nil
    reply(stderr: "security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain.\n", status: 44)
    assert_nil OSX::Keychain.internet_password_for(query)
  end

  def test_find_hex_password
    # Non-ASCII passwords are printed as hex by `security -g`
    reply(stderr: %{password: 0x70C3A43A2022776F7264  "p\\303\\244: \\"word"\n})
    assert_equal 'pä: "word', OSX::Keychain.internet_password_for(query)
  end

  def test_find_password_with_quotes
    reply(stderr: %{password: "a "quoted" pass"\n})
    assert_equal 'a "quoted" pass', OSX::Keychain.internet_password_for(query)
  end

  def test_find_empty_password
    reply(stderr: "password: \n")
    assert_equal '', OSX::Keychain.internet_password_for(query)
  end

  def test_find_arguments_are_not_shell_interpreted
    reply(stderr: %{password: "pw"\n})
    nasty = %{$(touch #{@dir}/pwned); `x` "q" 'q' \\ ; | & -g}
    OSX::Keychain.internet_password_for(query(account: nasty, server: '-s'))
    assert_equal [ 'find-internet-password', '-a', nasty, '-s', '-s', '-r', 'mysq', '-g' ], argv
    refute File.exist?(File.join(@dir, 'pwned'))
  end

  def test_find_auth_failure_raises_security_error
    reply(stderr: "security: SecKeychainSearchCopyNext: The user name or passphrase you entered is not correct.\n", status: 51)
    error = assert_raises(SecurityError) { OSX::Keychain.internet_password_for(query) }
    assert_equal 'The user name or passphrase you entered is not correct.', error.message
  end

  def test_find_user_cancel_raises_security_error
    reply(stderr: "security: SecKeychainItemCopyContent: User canceled the operation.\n", status: 128)
    assert_raises(SecurityError) { OSX::Keychain.internet_password_for(query) }
  end

  def test_find_other_failure_raises
    reply(stderr: "security: SecKeychainSearchCopyNext: A default keychain could not be found.\n", status: 25)
    error = assert_raises(StandardError) { OSX::Keychain.internet_password_for(query) }
    assert_equal 'A default keychain could not be found.', error.message
  end

  def test_find_missing_keys
    { account: 'account required', server: 'server required', protocol: 'protocol required' }.each do |key, message|
      error = assert_raises(ArgumentError) { OSX::Keychain.internet_password_for(query.reject { |k, _| k == key }) }
      assert_equal message, error.message
    end
    refute File.exist?(@log), 'security must not run with missing arguments'
  end

  def test_missing_security_binary
    OSX::Keychain.security_path = File.join(@dir, 'missing')
    assert_raises(StandardError) { OSX::Keychain.internet_password_for(query) }
  end

  # =============================
  # = set_internet_password_for =
  # =============================

  def test_set_password
    reply
    assert_equal true, OSX::Keychain::set_internet_password_for(query(password: 'new pw'))
    assert_equal [ 'add-internet-password', '-a', 'joe', '-s', 'db.example.com', '-r', 'mysq', '-t', 'dflt', '-U', '-w', 'new pw' ], argv
  end

  def test_set_password_with_options_and_unicode
    reply
    OSX::Keychain.set_internet_password_for(query(password: '-pä$s "\'', auth: OSX::Keychain::AuthenticationType::HTTPBasic, port: 8080, path: '/api'))
    assert_equal [ 'add-internet-password', '-a', 'joe', '-s', 'db.example.com', '-r', 'mysq', '-t', 'http', '-P', '8080', '-p', '/api', '-U', '-w', '-pä$s "\'' ], argv
  end

  def test_set_password_requires_password
    error = assert_raises(ArgumentError) { OSX::Keychain.set_internet_password_for(query) }
    assert_equal 'password required', error.message
  end

  def test_set_password_failure_raises
    reply(stderr: "security: SecKeychainItemCreateFromContent (<default>): The user name or passphrase you entered is not correct.\n", status: 51)
    assert_raises(SecurityError) { OSX::Keychain.set_internet_password_for(query(password: 'x')) }
    reply(stderr: "security: SecKeychainItemCreateFromContent (<default>): Some error.\n", status: 1)
    assert_raises(StandardError) { OSX::Keychain.set_internet_password_for(query(password: 'x')) }
  end

  # =================================
  # = destroy_internet_password_for =
  # =================================

  def test_destroy_password
    reply(stdout: ATTRIBUTES)
    assert_equal true, OSX::Keychain.destroy_internet_password_for(query)
    assert_equal %w[ delete-internet-password -a joe -s db.example.com -r mysq ], argv
    reply(stderr: "security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain.\n", status: 44)
    assert_equal false, OSX::Keychain.destroy_internet_password_for(query)
  end

  # =============
  # = Constants =
  # =============

  def test_constants
    assert_equal 'dflt', OSX::Keychain::AuthenticationType::Default
    assert_equal 'htps', OSX::Keychain::ProtocolType::HTTPS
    assert_equal 'ssh ', OSX::Keychain::ProtocolType::SSH
    OSX::Keychain::ProtocolType.constants.each do |name|
      assert_equal 4, OSX::Keychain::ProtocolType.const_get(name).bytesize, name
    end
  end
end
