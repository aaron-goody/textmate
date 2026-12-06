require_relative 'helper'
require 'digest/md5'
require 'fileutils'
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

  # ---- fake MySQL server (protocol 4.1, as spoken by ruby-mysql) ----------

  class FakeMySQL
    attr_reader :port, :queries

    # +tables+: { query prefix => [ [column names], [rows] ] }; other queries get OK.
    def initialize (tables)
      @tables, @queries = tables, []
      @server = TCPServer.new('127.0.0.1', 0)
      @port = @server.addr[1]
      @thread = Thread.new { loop { Thread.new(@server.accept) { |sock| serve(sock) rescue nil } } rescue nil }
    end

    def stop
      @server.close
      @thread.kill.join
    end

    private

    def packet (seq, payload)
      [ payload.bytesize ].pack('V')[0, 3] + [ seq ].pack('C') + payload.b
    end

    def lcs (str)
      str.nil? ? "\xfb".b : [ str.bytesize ].pack('C') + str.b
    end

    def read_packet (sock)
      header = sock.read(4) or return nil
      len = (header + "\0").unpack1('V') & 0xffffff
      sock.read(len)
    end

    def serve (sock)
      sock.write packet(0, [ 10 ].pack('C') + "5.5.0-fake\0" + [ 1 ].pack('V') + 'abcdefgh' + "\0" +
                           [ 0xf7ff ].pack('v') + [ 33 ].pack('C') + [ 2 ].pack('v') + "\0" * 13 + "ijklmnopqrst\0")
      read_packet(sock)
      sock.write packet(2, "\x00\x00\x00\x02\x00\x00\x00")
      while payload = read_packet(sock)
        break if payload.getbyte(0) == 1 # COM_QUIT
        query = payload[1..].force_encoding('UTF-8')
        @queries << query
        _, (columns, rows) = @tables.find { |prefix, _| query.start_with?(prefix) }
        if columns
          seq = 0
          sock.write packet(seq += 1, [ columns.size ].pack('C'))
          columns.each do |name|
            sock.write packet(seq += 1, lcs('def') + lcs('db') + lcs('t') + lcs('t') + lcs(name) + lcs(name) +
                                        "\x0c" + [ 33, 255, 253, 0, 0 ].pack('vVCvC') + "\0\0")
          end
          sock.write packet(seq += 1, "\xfe\x00\x00\x02\x00")
          rows.each { |row| sock.write packet(seq += 1, row.map { |col| lcs(col) }.join) }
          sock.write packet(seq + 1, "\xfe\x00\x00\x02\x00")
        else
          sock.write packet(1, "\x00\x01\x00\x02\x00\x00\x00")
        end
      end
      sock.close
    end
  end

  # ---- fake PostgreSQL server (protocol 3) --------------------------------

  class FakePostgres
    attr_reader :port, :queries, :startup

    def initialize (rows, password: nil)
      @rows, @password, @queries = rows, password, []
      @server = TCPServer.new('127.0.0.1', 0)
      @port = @server.addr[1]
      @thread = Thread.new { loop { Thread.new(@server.accept) { |sock| serve(sock) rescue nil } } rescue nil }
    end

    def stop
      @server.close
      @thread.kill.join
    end

    private

    def msg (type, body)
      type + [ body.bytesize + 4 ].pack('N') + body.b
    end

    def read_msg (sock)
      type = sock.read(1) or return nil
      [ type, sock.read(sock.read(4).unpack1('N') - 4) ]
    end

    def serve (sock)
      len = sock.read(4).unpack1('N')
      @startup = Hash[*sock.read(len - 4)[4..].split("\0")]
      if @password
        sock.write msg('R', [ 5 ].pack('N') + 'salt')
        _, body = read_msg(sock)
        expected = 'md5' + Digest::MD5.hexdigest(Digest::MD5.hexdigest(@password + @startup['user']) + 'salt')
        unless body.chomp("\0") == expected
          sock.write msg('E', "SFATAL\0Mpassword authentication failed\0\0")
          return sock.close
        end
      end
      sock.write msg('R', [ 0 ].pack('N'))
      sock.write msg('S', "client_encoding\0UTF8\0")
      sock.write msg('K', [ 42, 7 ].pack('NN'))
      sock.write msg('Z', 'I')
      while (type, body = read_msg(sock)) && type == 'Q'
        query = body.chomp("\0").force_encoding('UTF-8')
        @queries << query
        if query.include?('error')
          sock.write msg('E', "SERROR\0C42601\0Msyntax error at “error”\0\0")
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
  end

  def test_postgres_connection_with_md5_password
    @pg = FakePostgres.new([ %w[ id name ], [ [ '1', 'Zoë' ], [ '2', nil ] ] ], password: 'sécret')
    conn = PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', 'sécret')
    res = conn.query('SELECT * FROM users')
    assert_equal %w[ id name ], res.fields
    assert_equal [ [ '1', 'Zoë' ], [ '2', nil ] ], res.result
    assert_equal Encoding::UTF_8, res.result[0][1].encoding
    assert_equal({ 'user' => 'tester', 'database' => 'shop' }, @pg.startup)
    error = assert_raises(RuntimeError) { conn.query('error') }
    assert_includes error.message, 'syntax error at “error”'
    conn.close
  end

  def test_postgres_wrong_password
    @pg = FakePostgres.new([ [], [] ], password: 'right')
    error = assert_raises(RuntimeError) { PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', 'wrong') }
    assert_includes error.message, 'authentication failed'
    assert_raises(ArgumentError) { PGconn.new('127.0.0.1', @pg.port, '', '', 'shop', 'tester', nil) }
  end

  def test_pgconn_escape
    assert_equal %q{it\\'s a \\\\ test}, PGconn.escape(%q{it's a \\ test})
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

  def test_browser_query_error_postgresql
    @pg = FakePostgres.new([ [], [] ])
    configure('PostgreSQL', @pg.port)
    out, err, status = run_script('db_browser.rb', '--mode=frame', '--query=SELECT error')
    assert status.success?, err
    assert_includes out, 'syntax error at “error”'
  end

  def test_browser_mysql
    @mysql = FakeMySQL.new(
      'SELECT @@character_set_database' => [ %w[ server ], [ %w[ utf8 ] ] ],
      'SELECT * FROM users'             => [ %w[ id name ], [ [ '1', 'Zoë' ], [ '2', nil ] ] ],
      'SHOW DATABASES'                  => [ %w[ Database ], [ %w[ shop ], %w[ mysql ] ] ],
      'SHOW TABLES'                     => [ %w[ Tables ], [ %w[ users ], %w[ orders ] ] ])
    configure('MySQL', @mysql.port)
    out, err, status = run_script('db_browser.rb', '--query=SELECT * FROM users')
    assert status.success?, err
    assert_empty err
    assert_equal [ 'SELECT @@character_set_database AS server', 'SET NAMES utf8;', 'SELECT * FROM users LIMIT 10 OFFSET 0',
                   'SHOW DATABASES', 'SHOW TABLES' ], @mysql.queries
    assert_includes out, '<span>Zoë</span>'
    assert_includes out, "getData('shop', 'orders', '', 10, 0)"
    assert_match(/<a href="#" onclick="toggleDatabases\(this\)">mysql<\/a>/, out)
  end

  def test_browser_search_mysql
    @mysql = FakeMySQL.new('SELECT * FROM users' => [ %w[ id ], [ %w[ 7 ] ] ])
    configure('MySQL', @mysql.port)
    out, err, status = run_script('db_browser.rb', '--mode=search', '--database=shop', '--table=users', stdin: '{"name":"O\'Brien \"Bob\""}')
    assert status.success?, err
    assert_equal %q{SELECT * FROM users WHERE `name` = "O\\'Brien \\"Bob\\"" LIMIT 10 OFFSET 0}, @mysql.queries.last
    assert_includes out, 'Records 1 to 1'
  end

  def test_browser_tables_mysql
    @mysql = FakeMySQL.new('SHOW TABLES' => [ %w[ Tables ], [] ])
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
    @mysql = FakeMySQL.new('SHOW TABLES' => [ %w[ Tables ], [ %w[ users ], %w[ orders ] ] ],
                           'DESCRIBE users' => [ %w[ Field Type Null Key Default ], [ [ 'id', 'int', 'NO', 'PRI', nil ], [ 'name', 'text', 'YES', '', nil ] ] ])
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
    assert_equal "<script>window.location='http://dev.mysql.com/select'</script>\n", out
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
