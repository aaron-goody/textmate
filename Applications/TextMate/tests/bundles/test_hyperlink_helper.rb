require_relative 'helper'
require_relative 'fake_http'
require 'json'
require 'tmpdir'

# The lookup commands talk to a FakeHTTPServer (TM_WIKIPEDIA_API_URL,
# TM_DUCKDUCKGO_URL); Open RFC/Issue Link call /usr/bin/open, so only their
# error paths are run here.
class TestHyperlinkHelperBundle < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'Hyperlink Helper.tmbundle')
  HTML_LINK_FORMAT = '<a href="<%= e_sn url %>"<%= " title=\"\${1:#{e_sn title}}\"" unless title.nil? %>><%= e_sn input %></a>'

  # Run a bundle command the way TextMate does: its script in a temp file,
  # input on stdin, Bundle Support environment, BASH_ENV = bash_init.sh.
  # `pbpaste` is stubbed to print env['CLIPBOARD'], $DIALOG’s menu to pick
  # item env['MENU_CHOICE'] (and log the menu to env['MENU_LOG']).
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
      File.write(File.join(tmp, 'bin', 'dialog'), <<~'SH')
        #!/bin/sh
        [ "$1" = menu ] && [ -n "$MENU_LOG" ] && printf '%s' "$3" > "$MENU_LOG"
        [ -n "$MENU_CHOICE" ] && printf '<plist version="1.0"><dict><key>_index</key><integer>%s</integer></dict></plist>' "$MENU_CHOICE"
        exit 0
      SH
      File.chmod(0755, File.join(tmp, 'bin', 'dialog'))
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
        'DIALOG'            => File.join(tmp, 'bin', 'dialog'),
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


  # ==========
  # = Lookup =
  # ==========

  OPENSEARCH = [ 'nyc', [ 'New York City', 'NYC Ferry' ], [ '', '' ], [ 'https://en.wikipedia.org/wiki/New_York_City', 'https://en.wikipedia.org/wiki/NYC_Ferry' ] ]

  # Run lookup command +name+ against a FakeHTTPServer whose responses come
  # from the block; returns [stdout, stderr, status, server.requests].
  def lookup (name, input, env = {}, &handler)
    server = FakeHTTPServer.new(&handler)
    out, err, status = run_command(name, stdin: input, env: { 'TM_WIKIPEDIA_API_URL' => "#{server.url}/w/api.php", 'TM_DUCKDUCKGO_URL' => "#{server.url}/ddg/" }.merge(env))
    [ out.force_encoding('UTF-8'), err.force_encoding('UTF-8'), status, server.requests ]
  ensure
    server&.stop
  end

  def opensearch (result)
    ->(req) { req.path.start_with?('/w/api.php?') ? [ 200, { 'Content-Type' => 'application/json; charset=utf-8' }, JSON.generate(result) ] : [ 404, {}, '' ] }
  end

  def test_wikipedia_lookup_asks_which_article
    Dir.mktmpdir do |dir|
      log = File.join(dir, 'menu')
      out, err, status, requests = lookup('Lookup Word / Selection on Wikipedia and link', 'nyc', 'MENU_CHOICE' => '1', 'MENU_LOG' => log, &opensearch(OPENSEARCH))
      assert status.success?, err
      assert_empty err
      assert_equal '<a href="https://en.wikipedia.org/wiki/NYC_Ferry" title="${1:Wikipedia Entry: NYC Ferry}">nyc</a>', out
      assert_equal [ 'New York City', 'NYC Ferry' ], OSX::PropertyList.load(File.read(log)).map { |item| item['title'] }

      assert_equal 1, requests.size
      query = requests.first.query
      assert_equal({ 'action' => 'opensearch', 'format' => 'json', 'search' => 'nyc', 'limit' => '10' }, query.slice('action', 'format', 'search', 'limit'))
      assert_match(/\ATextMate-HyperlinkHelper\//, requests.first.headers['user-agent'])
    end
  end

  def test_wikipedia_lookup_menu_cancelled
    out, err, status, _ = lookup('Lookup Word / Selection on Wikipedia and link', 'nyc', &opensearch(OPENSEARCH))
    assert_equal 200, status.exitstatus, err # exit_discard
    assert_empty out
  end

  def test_wikipedia_lookup_single_result
    result = [ 'Zürich', [ 'Zürich' ], [ '' ], [ 'https://en.wikipedia.org/wiki/Z%C3%BCrich' ] ]
    out, err, status, requests = lookup('Lookup Word / Selection on Wikipedia and link', "Zürich\n", &opensearch(result))
    assert status.success?, err
    assert_equal %{<a href="https://en.wikipedia.org/wiki/Z%C3%BCrich" title="${1:Wikipedia Entry: Zürich}">Zürich\n</a>}, out
    assert_equal 'Zürich', requests.first.query['search']
  end

  def test_basic_wikipedia_takes_best_match
    out, err, status, requests = lookup('Basic Wikipedia', 'nyc', &opensearch(OPENSEARCH))
    assert status.success?, err
    assert_empty err
    assert_equal '<a href="https://en.wikipedia.org/wiki/New_York_City" title="${1:Wikipedia Entry: New York City}">nyc</a>', out
    assert_equal '1', requests.first.query['limit']
  end

  def test_wikipedia_no_results_and_errors
    [ 'Lookup Word / Selection on Wikipedia and link', 'Basic Wikipedia' ].each do |name|
      _, err, status, _ = lookup(name, 'zzqq', &opensearch([ 'zzqq', [], [], [] ]))
      assert_equal 206, status.exitstatus, err
      assert_equal 'No Wikipedia article found for “zzqq”.', err.chomp

      _, err, status, _ = lookup(name, 'x') { [ 503, {}, 'busy' ] }
      assert_equal 206, status.exitstatus, err
      assert_equal 'Wikipedia responded with “503 Fake”.', err.chomp

      _, err, status, _ = lookup(name, 'x') { [ 200, {}, '<html>' ] }
      assert_equal 206, status.exitstatus, err
      assert_equal 'Unexpected response from Wikipedia.', err.chomp
    end
  end

  def test_wikipedia_connection_error
    port = TCPServer.open('127.0.0.1', 0) { |s| s.addr[1] }
    _, err, status = run_command('Basic Wikipedia', stdin: 'x', env: { 'TM_WIKIPEDIA_API_URL' => "http://127.0.0.1:#{port}/w/api.php" })
    assert_equal 206, status.exitstatus, err
    assert_match(/\ACould not connect to 127\.0\.0\.1: /, err)
  end

  # Fake DuckDuckGo: «/ddg/?q=\…» redirects to «/page» on the same server, as localhost.
  def duckduckgo (style, title: 'A <b>Page</b> &amp; Title')
    lambda do |req|
      if req.path.start_with?('/ddg/')
        target = req.query['q'] == '\\nothing' ? nil : "http://localhost:#{req.headers['host'][/\d+\z/]}/page?q=#{URI.encode_www_form_component(req.query['q'])}"
        case [ style, target.nil? ]
          in [ _, true ]        then [ 200, {}, '<html><head><title>DuckDuckGo</title></head></html>' ]
          in [ :location, _ ]   then [ 303, { 'Location' => target }, '' ]
          in [ :meta, _ ]       then [ 200, {}, "<html><head><meta http-equiv='refresh' content='0; url=/l/?uddg=#{URI.encode_www_form_component(target)}&amp;rut=abc'></head></html>" ]
        end
      elsif req.path.start_with?('/page')
        [ 200, {}, "<html><head>\n<TITLE>\n  #{title.gsub('<b>', '').gsub('</b>', '')}\n</TITLE></head></html>" ]
      end
    end
  end

  def test_web_lookup_and_link
    [ :location, :meta ].each do |style|
      out, err, status, requests = lookup('Lookup Word / Selection on the Web and Link', 'ruby lang', &duckduckgo(style))
      assert status.success?, err
      assert_empty err
      assert_match(%r{\A<a href="http://localhost:\d+/page\?q=%5Cruby\+lang" title="\$\{1:A Page & Title\}">ruby lang</a>\z}, out)
      assert_equal '\\ruby lang', requests.first.query['q']
      assert_equal 2, requests.size
    end
  end

  def test_web_lookup_without_title
    out, err, status, _ = lookup('Lookup Word / Selection on the Web and Link', 'x', &duckduckgo(:location, title: ''))
    assert status.success?, err
    assert_match(%r{\A<a href="http://localhost:\d+/page\?q=%5Cx">x</a>\z}, out)
  end

  def test_web_lookup_no_results
    _, err, status, _ = lookup('Lookup Word / Selection on the Web and Link', 'nothing', &duckduckgo(:meta))
    assert_equal 206, status.exitstatus, err
    assert_equal 'No results found for “nothing”.', err.chomp
  end
end
