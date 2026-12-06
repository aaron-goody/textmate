require_relative 'helper'
require 'digest/md5'
require 'digest/sha1'
require 'digest/sha2'
require 'fileutils'
require 'openssl'
require 'socket'
require 'stringio'
require 'tmpdir'

# SQL bundle: the database browser, completion and documentation commands talk
# to MySQL/PostgreSQL through the pure-Ruby drivers vendored in
# Support/lib/connectors. Fake servers speaking just enough of each wire
# protocol stand in for real databases.
class TestSQL < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'SQL.tmbundle')
  SUPPORT = File.join(BUNDLE, 'Support')

  $LOAD_PATH << File.join(SUPPORT, 'lib', 'connectors')
  require 'postgres-compat'

  # Self-signed certificate for the fake servers’ TLS; its key is also the
  # RSA key MySQL’s caching_sha2_password hands out without TLS.
  def self.server_key
    @server_key ||= OpenSSL::PKey::RSA.new(2048)
  end

  def self.server_context
    @server_context ||= begin
      cert = OpenSSL::X509::Certificate.new
      cert.version    = 2
      cert.serial     = 1
      cert.subject    = cert.issuer = OpenSSL::X509::Name.parse('/CN=127.0.0.1')
      cert.public_key = server_key
      cert.not_before = Time.now - 60
      cert.not_after  = Time.now + 3600
      cert.sign(server_key, 'SHA256')
      context = OpenSSL::SSL::SSLContext.new
      context.cert, context.key = cert, server_key
      context
    end
  end

  class FakeServer
    attr_reader :port

    def initialize
      @server = TCPServer.new('127.0.0.1', 0)
      @port = @server.addr[1]
      @thread = Thread.new { loop { Thread.new(@server.accept) { |sock| serve(sock) rescue nil } } rescue nil }
    end

    def stop
      @server.close
      @thread.kill.join
    end

    private

    def start_tls (sock)
      ssl = OpenSSL::SSL::SSLSocket.new(sock, TestSQL.server_context)
      ssl.sync_close = true
      ssl.accept
    end
  end

  # ---- fake MySQL server (protocol 4.1, as spoken by ruby-mysql) ----------

  class FakeMySQL < FakeServer
    attr_reader :queries, :auth_path, :charset, :user, :database, :tls

    # +tables+: { query prefix => [ [column names], [rows] ] }; other queries get OK.
    # +password+: nil accepts any credentials.
    # +plugin+: the account’s authentication plugin; +greeting_plugin+ is the
    # one offered first (a difference makes the server switch plugins).
    # +cached+: whether caching_sha2_password has the password cached (fast auth).
    # +tls+: offer TLS (CLIENT_SSL).
    def initialize (tables, password: nil, plugin: 'caching_sha2_password', greeting_plugin: plugin, cached: false, tls: false)
      @tables, @queries = tables, []
      @password, @plugin, @greeting_plugin, @cached, @offer_tls = password, plugin, greeting_plugin, cached, tls
      super()
    end

    private

    def lcs (str)
      str.nil? ? "\xfb".b : [ str.bytesize ].pack('C') + str.b
    end

    def write (payload)
      @sock.write [ payload.bytesize ].pack('V')[0, 3] + [ @seq ].pack('C') + payload.b
      @seq += 1
    end

    def read
      header = @sock.read(4) or return nil
      len = (header + "\0").unpack1('V') & 0xffffff
      @seq = header.getbyte(3) + 1
      @sock.read(len)
    end

    def ok
      write "\x00\x00\x00\x02\x00\x00\x00"
    end

    def access_denied
      write "\xff".b + [ 1045 ].pack('v') + "#28000Access denied for user '#{@user}'@'localhost' (using password: YES)"
      @sock.close
      nil
    end

    def xor (a, b)
      a.bytes.each_with_index.map { |byte, i| byte ^ b.getbyte(i % b.bytesize) }.pack('C*')
    end

    def scramble_for (plugin, scramble)
      case plugin
      when 'mysql_native_password'
        hash = Digest::SHA1.digest(@password)
        xor(hash, Digest::SHA1.digest(scramble + Digest::SHA1.digest(hash)))
      when 'caching_sha2_password'
        hash = Digest::SHA256.digest(@password)
        xor(hash, Digest::SHA256.digest(Digest::SHA256.digest(hash) + scramble))
      end
    end

    # Returns true when the client is authenticated (OK not yet sent).
    def authenticate (scramble, client_plugin, data)
      if client_plugin != @plugin
        write "\xfe".b + @plugin + "\0" + scramble + "\0"
        data = read
      end
      return true if @password.nil?
      return false unless @password.empty? ? data.empty? : data == scramble_for(@plugin, scramble)
      return (@auth_path = :native) if @plugin == 'mysql_native_password'
      return (@auth_path = :fast) && write("\x01\x03") if @cached

      write "\x01\x04" # perform full authentication
      data = read
      if @tls
        @auth_path = :full_tls
        data == @password.b + "\0"
      elsif data == "\x02" # request public key
        write "\x01" + TestSQL.server_key.public_to_pem
        @auth_path = :full_rsa
        xor(TestSQL.server_key.decrypt(read, 'rsa_padding_mode' => 'oaep'), scramble) == @password.b + "\0"
      else
        false
      end
    end

    def serve (sock)
      @sock, @seq, @tls = sock, 0, false
      scramble = 'abcdefghijklmnopqrst'
      capabilities = 0x000ff7ff | (@offer_tls ? 0x800 : 0)
      write [ 10 ].pack('C') + "8.4.0-fake\0" + [ 1 ].pack('V') + scramble[0, 8] + "\0" +
            [ capabilities & 0xffff, 255, 2, capabilities >> 16, 21 ].pack('vCvvC') + "\0" * 10 + scramble[8..] + "\0" + @greeting_plugin + "\0"
      packet = read
      if packet.bytesize == 32 && packet.unpack1('V') & 0x800 != 0
        @sock, @tls = start_tls(sock), true
        packet = read
      end
      flags, @charset = packet.unpack('VxxxxC')
      @user, len = packet[32..].unpack('Z*C')
      data = packet[32 + @user.bytesize + 2, len]
      rest = packet[32 + @user.bytesize + 2 + len..]
      @database, rest = rest.unpack('Z*a*') if flags & 0x8 != 0
      client_plugin = rest.unpack1('Z*')
      return access_denied unless authenticate(scramble, client_plugin, data)
      ok

      while payload = read
        break if payload.getbyte(0) == 1 # COM_QUIT
        query = payload[1..].force_encoding('UTF-8')
        @queries << query
        _, (columns, rows) = @tables.find { |prefix, _| query.start_with?(prefix) }
        if columns
          write [ columns.size ].pack('C')
          columns.each do |name|
            write lcs('def') + lcs('db') + lcs('t') + lcs('t') + lcs(name) + lcs(name) + "\x0c" + [ 45, 255, 253, 0, 0 ].pack('vVCvC') + "\0\0"
          end
          write "\xfe\x00\x00\x02\x00"
          rows.each { |row| write row.map { |col| lcs(col) }.join }
          write "\xfe\x00\x00\x02\x00"
        else
          ok
        end
      end
      @sock.close
    end
  end

  # ---- fake PostgreSQL server (protocol 3) --------------------------------

  class FakePostgres < FakeServer
    attr_reader :queries, :startup, :auth, :ssl

    # +auth+: :trust, :md5 or :scram (needs +password+); +ssl+: accept SSLRequest.
    # +scs+: the server’s standard_conforming_strings.
    def initialize (rows, password: nil, auth: password ? :md5 : :trust, ssl: false, scs: 'on', bad_signature: false)
      @rows, @password, @auth_method, @offer_ssl, @scs, @bad_signature, @queries = rows, password, auth, ssl, scs, bad_signature, []
      super()
    end

    private

    def msg (type, body)
      type + [ body.bytesize + 4 ].pack('N') + body.b
    end

    def read_msg (sock)
      type = sock.read(1) or return nil
      [ type, sock.read(sock.read(4).unpack1('N') - 4) ]
    end

    def auth_failed (sock)
      sock.write msg('E', "SFATAL\0VFATAL\0C28P01\0Mpassword authentication failed for user \"#{@startup['user']}\"\0\0")
      sock.close
      nil
    end

    def hmac (key, data)
      OpenSSL::HMAC.digest('SHA256', key, data)
    end

    def scram (sock)
      sock.write msg('R', [ 10 ].pack('N') + (@ssl ? "SCRAM-SHA-256-PLUS\0" : '') + "SCRAM-SHA-256\0\0")
      _, body = read_msg(sock)
      mechanism, len = body.unpack('Z*N')
      client_first = body[mechanism.bytesize + 5, len]
      return auth_failed(sock) unless mechanism == 'SCRAM-SHA-256' && client_first.start_with?('n,,')
      client_first_bare = client_first[3..]
      nonce = client_first_bare[/(?:\A|,)r=([^,]+)/, 1] + 'Srv+N0nce/0123'
      salt = 'salt of the earth'
      server_first = "r=#{nonce},s=#{[ salt ].pack('m0')},i=4096"
      sock.write msg('R', [ 11 ].pack('N') + server_first)

      _, client_final = read_msg(sock)
      without_proof, proof = client_final.split(',p=', 2)
      return auth_failed(sock) unless without_proof == "c=biws,r=#{nonce}"
      salted_password = OpenSSL::KDF.pbkdf2_hmac(@password, salt: salt, iterations: 4096, length: 32, hash: 'SHA256')
      stored_key = Digest::SHA256.digest(hmac(salted_password, 'Client Key'))
      auth_message = [ client_first_bare, server_first, without_proof ].join(',')
      client_key = proof.unpack1('m').bytes.zip(hmac(stored_key, auth_message).bytes).map { |a, b| a ^ b }.pack('C*')
      return auth_failed(sock) unless Digest::SHA256.digest(client_key) == stored_key

      signature = hmac(hmac(salted_password, @bad_signature ? 'Wrong Key' : 'Server Key'), auth_message)
      sock.write msg('R', [ 12 ].pack('N') + "v=#{[ signature ].pack('m0')}")
      @auth = :scram
    end

    def serve (sock)
      @ssl = false
      len, code = sock.read(8).unpack('NN')
      if code == 80877103 # SSLRequest
        sock.write(@offer_ssl ? 'S' : 'N')
        sock, @ssl = start_tls(sock), true if @offer_ssl
        len, code = sock.read(8).unpack('NN')
      end
      @startup = Hash[*sock.read(len - 8).split("\0")]

      case @auth_method
      when :md5
        sock.write msg('R', [ 5 ].pack('N') + 'salt')
        _, body = read_msg(sock)
        expected = 'md5' + Digest::MD5.hexdigest(Digest::MD5.hexdigest(@password + @startup['user']) + 'salt')
        return auth_failed(sock) unless body.chomp("\0") == expected
        @auth = :md5
      when :scram
        scram(sock) or return
      end

      sock.write msg('R', [ 0 ].pack('N'))
      sock.write msg('S', "client_encoding\0UTF8\0")
      sock.write msg('S', "standard_conforming_strings\0#{@scs}\0")
      sock.write msg('K', [ 42, 7 ].pack('NN'))
      sock.write msg('Z', 'I')
      while (type, body = read_msg(sock)) && type == 'Q'
        query = body.chomp("\0").force_encoding('UTF-8')
        @queries << query
        if query.include?('error')
          sock.write msg('E', "SERROR\0VERROR\0C42601\0Msyntax error at “error” <here>\0P8\0\0")
        else
          columns, rows = @rows
          sock.write msg('T', [ columns.size ].pack('n') + columns.map { |name| name.b + "\0" + [ 0, 0, 25, -1, -1, 0 ].pack('NnNnNn') }.join)
          rows.each { |row| sock.write msg('D', [ row.size ].pack('n') + row.map { |col| col.nil? ? [ -1 ].pack('N') : [ col.bytesize ].pack('N') + col.b }.join) }
          sock.write msg('C', "SELECT #{rows.size}\0")
        end
        sock.write msg('Z', 'I')
      end
      sock.close
    end
  end

  def setup
    @dir = Dir.mktmpdir('sql_test')
    @bin = File.join(@dir, 'bin')
    FileUtils.mkdir_p([ @bin, File.join(@dir, 'Library', 'Preferences') ])
    fake('pbcopy', "#!/bin/sh\ncat > '#{@dir}/clipboard'\n")
    fake('security', "#!/bin/sh\nexit 44\n") # errSecItemNotFound: no stored password
    File.write(File.join(@dir, 'prelude.rb'), <<~RUBY)
      require ENV['TM_SUPPORT_PATH'] + '/lib/osx/keychain'
      OSX::Keychain.security_path = #{File.join(@bin, 'security').inspect}
    RUBY
  end

  def teardown
    @mysql&.stop
    @pg&.stop
    FileUtils.rm_rf(@dir)
  end

  def fake (name, script)
    File.write(File.join(@bin, name), script)
    File.chmod(0755, File.join(@bin, name))
  end

  # The password security(1) finds in the keychain.
  def keychain_password (password)
    fake('security', "#!/bin/sh\necho 'password: 0x#{password.unpack1('H*')}  \"…\"' >&2\n")
  end

  # What the Preferences dialog (connections.nib) stores in TextMate’s defaults.
  def configure (server_type, port, database = 'shop')
    plist = { 'SQL Connections' => [ { 'title' => 'other', 'hostName' => '10.0.0.1', 'userName' => 'x' },
                                     { 'title' => 'test', 'serverType' => server_type, 'hostName' => '127.0.0.1',
                                       'userName' => 'tester', 'database' => database, 'port' => port.to_s } ],
              'SQL Active Connection' => [ '1' ] }
    File.write(File.join(@dir, 'Library', 'Preferences', 'test.textmate.plist'), plist.to_plist)
  end

  def env (extra = {})
    {
      'TM_BUNDLE_SUPPORT'  => SUPPORT,
      'TM_BUNDLED_RUBY'    => RbConfig.ruby,
      'TM_APP_IDENTIFIER'  => 'test.textmate',
      'TM_SQL_CONNECTION'  => nil,
      'HOME'               => @dir,
      'PATH'               => [ @bin, File.join(BundleSupportTest::SUPPORT, 'bin'), ENV['PATH'] ].join(':'),
      'TM_THEME_PATH'      => File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes'),
      'DIALOG'             => File.join(@bin, 'no-dialog'),
    }.merge(extra)
  end

  def run_script (script, *args, stdin: '', extra: {}, flags: [ '-W:deprecated' ])
    out, err, status = Open3.capture3(env(extra), RbConfig.ruby, *flags, '-r', File.join(@dir, 'prelude.rb'), '--',
                                      File.join(SUPPORT, 'bin', script), *args, stdin_data: stdin)
    err = err.lines.reject { |line| line.start_with?(BundleSupportTest::SUPPORT) && line.include?(': warning: ') }.join
    [ out, err, status ]
  end

  def command (name)
    OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', "#{name}.tmCommand")))['command']
  end

  # ---- MySQL authentication -------------------------------------------------

  def browse_mysql (password, **options)
    @mysql = FakeMySQL.new({ 'SHOW DATABASES' => [ %w[ Database ], [ %w[ shop ] ] ], 'SHOW TABLES' => [ %w[ Tables ], [] ] }, password: password, **options)
    configure('MySQL', @mysql.port)
    keychain_password(password)
    out, err, status = run_script('db_browser.rb')
    assert status.success?, err
    assert_empty err
    out
  end

  def test_mysql_caching_sha2_fast_auth
    out = browse_mysql('sécret', cached: true)
    assert_equal :fast, @mysql.auth_path
    assert_includes out, 'toggleDatabases(this)">shop</a>'
    assert_equal [ 'tester', 'shop' ], [ @mysql.user, @mysql.database ]
    assert_equal 45, @mysql.charset # utf8mb4
  end

  def test_mysql_caching_sha2_full_auth_over_tls
    out = browse_mysql('sécret', tls: true)
    assert_equal :full_tls, @mysql.auth_path
    assert @mysql.tls
    assert_includes out, 'toggleDatabases(this)">shop</a>'
  end

  def test_mysql_caching_sha2_full_auth_with_rsa_key
    out = browse_mysql('a password longer than the 20 byte scramble')
    assert_equal :full_rsa, @mysql.auth_path
    refute @mysql.tls
    assert_includes out, 'toggleDatabases(this)">shop</a>'
  end

  def test_mysql_native_password
    out = browse_mysql('sécret', plugin: 'mysql_native_password')
    assert_equal :native, @mysql.auth_path
    assert_includes out, 'toggleDatabases(this)">shop</a>'
  end

  def test_mysql_auth_plugin_switch
    out = browse_mysql('sécret', greeting_plugin: 'mysql_native_password', cached: true)
    assert_equal :fast, @mysql.auth_path
    assert_includes out, 'toggleDatabases(this)">shop</a>'
  end

  def test_mysql_wrong_password
    @mysql = FakeMySQL.new({}, password: 'right', cached: true)
    keychain_password('wrong')
    $LOAD_PATH.include?(File.join(SUPPORT, 'lib', 'connectors')) and require 'mysql'
    error = assert_raises(Mysql::ServerError::AccessDeniedError) do
      Mysql.connect('127.0.0.1', 'tester', 'wrong', 'shop', @mysql.port, get_server_public_key: true)
    end
    assert_includes error.message, 'Access denied' # what get_connection looks for
  end

  # ---- PostgreSQL driver ----------------------------------------------------

  def test_postgres_messages_round_trip
    query = PostgresPR::Query.new("SELECT 'ünïcødé'")
    msg = PostgresPR::Message.read(StringIO.new(query.dump))
    assert_kind_of PostgresPR::Query, msg
    assert_equal "SELECT 'ünïcødé'".b, msg.query

    row = PostgresPR::DataRow.new([ 'a', nil, 'ü' ])
    assert_equal [ 'a', nil, 'ü'.b ], PostgresPR::Message.read(StringIO.new(row.dump)).columns

    startup = PostgresPR::StartupMessage.new(PostgresPR::PROTO_VERSION, 'user' => 'me', 'database' => 'db').dump
    assert_equal({ 'user' => 'me', 'database' => 'db' }, PostgresPR::Message.read(StringIO.new(startup), true).params)

    sasl = PostgresPR::Message.read(StringIO.new("R\0\0\0\x2a\0\0\0\x0aSCRAM-SHA-256-PLUS\0SCRAM-SHA-256\0\0"))
    assert_equal %w[ SCRAM-SHA-256-PLUS SCRAM-SHA-256 ], sasl.mechanisms
    assert_equal "p\0\0\0\x18SCRAM-SHA-256\0\0\0\0\x02n,".b, PostgresPR::SASLInitialResponse.new('SCRAM-SHA-256', 'n,').dump
    unknown = PostgresPR::Message.read(StringIO.new("R\0\0\0\x0a\0\0\0\x07xy"))
    assert_equal 7, unknown.auth_type
  end

  # RFC 7677, section 3.
  def test_scram_sha_256_test_vector
    scram = PostgresPR::ScramSHA256.new('pencil', 'rOprNGfwEbeRWgbNEkqO', user: 'user')
    assert_equal 'n,,n=user,r=rOprNGfwEbeRWgbNEkqO', scram.client_first_message
    assert_equal 'c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ=',
                 scram.client_final_message('r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096')
    scram.verify_server_final('v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=')
    error = assert_raises(RuntimeError) { scram.verify_server_final('v=AAAA') }
    assert_includes error.message, 'server signature mismatch'
    assert_raises(RuntimeError) { scram.verify_server_final('e=invalid-proof') }
    assert_raises(RuntimeError) { PostgresPR::ScramSHA256.new('x', 'abc').tap(&:client_first_message).client_final_message('r=xyz,s=c2FsdA==,i=1') }
  end

  def test_saslprep
    assert_equal 'IX'.b, PostgresPR::ScramSHA256.saslprep("I­X")
    assert_equal 'IX'.b, PostgresPR::ScramSHA256.saslprep("Ⅸ")
    assert_equal 'a b'.b, PostgresPR::ScramSHA256.saslprep("a b")
    assert_equal "a\u0007".b, PostgresPR::ScramSHA256.saslprep("a\u0007")  # prohibited: used as is
    assert_equal "\xff".b, PostgresPR::ScramSHA256.saslprep("\xff".b)      # not UTF-8: used as is
  end

  def test_postgres_connection_with_md5_password
    @pg = FakePostgres.new([ %w[ id name ], [ [ '1', 'Zoë' ], [ '2', nil ] ] ], password: 'sécret')
    conn = PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', 'sécret')
    assert_equal :md5, @pg.auth
    res = conn.query('SELECT * FROM users')
    assert_equal %w[ id name ], res.fields
    assert_equal [ [ '1', 'Zoë' ], [ '2', nil ] ], res.result
    assert_equal Encoding::UTF_8, res.result[0][1].encoding
    assert_equal({ 'user' => 'tester', 'database' => 'shop', 'client_encoding' => 'UTF8' }, @pg.startup)
    error = assert_raises(RuntimeError) { conn.query('error') }
    assert_equal 'ERROR:  syntax error at “error” <here>', error.message
    conn.close
  end

  def test_postgres_scram_sha_256
    # The server stored the NFKC form, the client types the decomposed one.
    @pg = FakePostgres.new([ %w[ n ], [ %w[ 1 ] ] ], password: 'sécret', auth: :scram)
    conn = PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', "sécret")
    assert_equal :scram, @pg.auth
    refute @pg.ssl
    assert_equal [ %w[ 1 ] ], conn.query('SELECT 1').result
    conn.close
  end

  def test_postgres_scram_over_ssl
    @pg = FakePostgres.new([ %w[ n ], [ %w[ 1 ] ] ], password: 'sécret', auth: :scram, ssl: true)
    conn = PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', 'sécret')
    assert @pg.ssl
    assert_equal :scram, @pg.auth
    assert_equal [ %w[ 1 ] ], conn.query('SELECT 1').result
    conn.close
  end

  def test_postgres_ssl_required
    @pg = FakePostgres.new([ [], [] ])
    error = assert_raises(RuntimeError) { PostgresPR::Connection.new('shop', 'tester', nil, "tcp://127.0.0.1:#{@pg.port}", ssl: :require) }
    assert_includes error.message, 'SSL was required'
    PostgresPR::Connection.new('shop', 'tester', nil, "tcp://127.0.0.1:#{@pg.port}", ssl: :disable).close
  end

  def test_postgres_scram_failures
    @pg = FakePostgres.new([ [], [] ], password: 'right', auth: :scram)
    error = assert_raises(RuntimeError) { PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', 'wrong') }
    assert_equal 'FATAL:  password authentication failed for user "tester"', error.message
    assert_raises(ArgumentError) { PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', nil) }
    @pg.stop

    @pg = FakePostgres.new([ [], [] ], password: 'right', auth: :scram, bad_signature: true)
    error = assert_raises(RuntimeError) { PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', 'right') }
    assert_includes error.message, 'server signature mismatch'
  end

  def test_postgres_wrong_password
    @pg = FakePostgres.new([ [], [] ], password: 'right')
    error = assert_raises(RuntimeError) { PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', 'wrong') }
    assert_includes error.message, 'authentication failed'
    assert_raises(ArgumentError) { PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', nil) }
  end

  def test_pgconn_escape
    assert_equal %q{it''s a \\ test}, PGconn.escape(%q{it's a \\ test})
    @pg = FakePostgres.new([ [], [] ], scs: 'off')
    conn = PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', nil)
    assert_equal %q{it''s a \\\\ test}, conn.escape_string(%q{it's a \\ test})
    conn.close
    @pg.stop
    @pg = FakePostgres.new([ [], [] ], scs: 'on')
    conn = PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', nil)
    assert_equal %q{it''s a \\ test}, conn.escape_string(%q{it's a \\ test})
    conn.close
  end

  # ---- database browser -----------------------------------------------------

  def test_browser_query_postgresql
    @pg = FakePostgres.new([ %w[ id name ], [ [ '1', 'Zoë <admin>' ], [ '2', "\xff\xfe".b ] ] ])
    configure('PostgreSQL', @pg.port)
    out, err, status = run_script('db_browser.rb', '--query=SELECT * FROM users;')
    assert status.success?, err
    assert_empty err
    assert_equal "SELECT * FROM users LIMIT 10 OFFSET 0", @pg.queries.first
    assert_includes out, '<h2>SELECT * FROM users;</h2>'
    assert_includes out, '<span>Zoë &lt;admin&gt;</span>'
    assert_includes out, '<span>??</span>' # not UTF-8
    assert_includes out, 'Records 1 to 2'
    assert_includes out, 'shell_run("tmruby", '
  end

  def test_browser_postgresql_scram_password_from_keychain
    @pg = FakePostgres.new([ %w[ datname ], [ %w[ shop ] ] ], password: 'sécret', auth: :scram, ssl: true)
    configure('PostgreSQL', @pg.port)
    keychain_password('sécret')
    out, err, status = run_script('db_browser.rb')
    assert status.success?, err
    assert_empty err
    assert_equal [ :scram, true ], [ @pg.auth, @pg.ssl ]
    assert_includes out, 'toggleDatabases(this)">shop</a>'
  end

  def test_browser_query_error_postgresql
    @pg = FakePostgres.new([ [], [] ])
    configure('PostgreSQL', @pg.port)
    out, err, status = run_script('db_browser.rb', '--mode=frame', '--query=SELECT error')
    assert status.success?, err
    assert_includes out, 'ERROR:  syntax error at “error” &lt;here&gt;'
  end

  def test_browser_search_postgresql
    @pg = FakePostgres.new([ %w[ id ], [ %w[ 7 ] ] ])
    configure('PostgreSQL', @pg.port)
    out, err, status = run_script('db_browser.rb', '--mode=search', '--database=shop', '--table=users', stdin: '{"name":"O\'Brien \\\\ Bob","a\"b":3}')
    assert status.success?, err
    assert_equal %q{SELECT * FROM users WHERE "name" = 'O''Brien \\ Bob' AND "a""b" = 3 LIMIT 10 OFFSET 0}, @pg.queries.last
    assert_includes out, 'Records 1 to 1'
  end

  def test_browser_mysql
    @mysql = FakeMySQL.new({
      'SELECT * FROM users'             => [ %w[ id name ], [ [ '1', 'Zoë' ], [ '2', nil ] ] ],
      'SHOW DATABASES'                  => [ %w[ Database ], [ %w[ shop ], %w[ mysql ] ] ],
      'SHOW TABLES'                     => [ %w[ Tables ], [ %w[ users ], %w[ orders ] ] ] })
    configure('MySQL', @mysql.port)
    out, err, status = run_script('db_browser.rb', '--query=SELECT * FROM users')
    assert status.success?, err
    assert_empty err
    assert_equal [ 'SELECT * FROM users LIMIT 10 OFFSET 0', 'SHOW DATABASES', 'SHOW TABLES' ], @mysql.queries
    assert_includes out, '<span>Zoë</span>'
    assert_includes out, "getData('shop', 'orders', '', 10, 0)"
    assert_match(/<a href="#" onclick="toggleDatabases\(this\)">mysql<\/a>/, out)
  end

  def test_browser_search_mysql
    @mysql = FakeMySQL.new({ 'SELECT * FROM users' => [ %w[ id ], [ %w[ 7 ] ] ] })
    configure('MySQL', @mysql.port)
    out, err, status = run_script('db_browser.rb', '--mode=search', '--database=shop', '--table=users', stdin: '{"name":"O\'Brien \"Bob\"","a`b":3}')
    assert status.success?, err
    assert_equal %q{SELECT * FROM users WHERE `name` = "O\\'Brien \\"Bob\\"" AND `a``b` = 3 LIMIT 10 OFFSET 0}, @mysql.queries.last
    assert_includes out, 'Records 1 to 1'
  end

  def test_browser_tables_mysql
    @mysql = FakeMySQL.new({ 'SHOW TABLES' => [ %w[ Tables ], [] ] })
    configure('MySQL', @mysql.port)
    out, err, status = run_script('db_browser.rb', '--mode=tables', '--database=shop')
    assert status.success?, err
    assert_includes out, 'No tables to show'
  end

  def test_browser_without_configuration
    out, err, status = run_script('db_browser.rb')
    assert status.success?, err
    assert_includes out, 'Configuration'
    assert_includes out, File.read(File.join(SUPPORT, 'install.html'))[0, 40]
  end

  def test_browser_connection_error
    server = TCPServer.new('127.0.0.1', 0)
    port = server.addr[1]
    server.close
    configure('PostgreSQL', port)
    out, err, status = run_script('db_browser.rb')
    assert status.success?, err
    assert_includes out, '<h1>Connection Error</h1>'
  end

  # ---- completion and documentation ---------------------------------------

  def test_completion
    @mysql = FakeMySQL.new({ 'SHOW TABLES' => [ %w[ Tables ], [ %w[ users ], %w[ orders ] ] ],
                             'DESCRIBE users' => [ %w[ Field Type Null Key Default ], [ [ 'id', 'int', 'NO', 'PRI', nil ], [ 'name', 'text', 'YES', '', nil ] ] ] })
    configure('MySQL', @mysql.port)
    out, err, status = run_script('completion.rb', extra: { 'TM_CURRENT_LINE' => 'SELECT * FROM üs us', 'TM_LINE_INDEX' => '20' })
    assert status.success?, err
    assert_equal 'ers.', out
    out, err, status = run_script('completion.rb', extra: { 'TM_CURRENT_LINE' => 'SELECT users.na FROM users', 'TM_LINE_INDEX' => '15' })
    assert status.success?, err
    assert_equal 'me', out
  end

  def test_documentation_for_current_word
    configure('MySQL', 3306)
    code = command('Document for Current Word')
    assert_match(/\A#!\/usr\/bin\/env tmruby -w\n/, code)
    out, err, status = Open3.capture3(env('TM_CURRENT_WORD' => 'SELECT'), RbConfig.ruby, '-w', '-r', File.join(@dir, 'prelude.rb'), '-e', code)
    assert status.success?, err
    assert_empty err.lines.reject { |line| line.start_with?(BundleSupportTest::SUPPORT) }.join
    assert_equal "<script>window.location='https://dev.mysql.com/doc/search/?q=select'</script>\n", out
  end

  def test_copy_condensed_sql
    code = command('Copy Condensed SQL')
    selection = <<~XML
      <keyword.other.DML.sql>SELECT</keyword.other.DML.sql>  *
        <comment.line.double-dash.sql>-- all of them</comment.line.double-dash.sql>
      FROM   users WHERE name = <string.quoted.single.sql>'a  &amp;  b'</string.quoted.single.sql> AND id &lt; 3
    XML
    out, err, status = Open3.capture3(env, RbConfig.ruby, '-W:deprecated', '-e', code, stdin_data: selection)
    assert status.success?, err
    assert_empty err
    assert_equal "Copied SQL to Clipboard\n", out
    assert_equal "SELECT * FROM users WHERE name = 'a  &  b' AND id < 3 ", File.read(File.join(@dir, 'clipboard'))
  end

  def test_commands_use_tmruby
    [ 'Execute Line : Selection as Query', 'Table Browser' ].each do |name|
      assert_match(/^tmruby "\$TM_BUNDLE_SUPPORT\/bin\/db_browser.rb"/, command(name))
    end
    refute_match(/ruby18/, File.read(File.join(SUPPORT, 'templates', 'head.rhtml')))
  end
end
