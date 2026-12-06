require_relative 'helper'
require 'tempfile'
require 'tmpdir'
require 'zlib'

# HTML bundle: text filters, tag helpers, drag commands, persistent
# includes and Tidy, run the way TextMate runs commands.
class TestHTML < Minitest::Test
  BUNDLE = File.join(BundlesTest::DIR, 'HTML.tmbundle')

  def item (path)
    OSX::PropertyList.load(File.binread(File.join(BUNDLE, path)))
  end

  # Like TextMate: commands without a shebang run in bash after bash_init.sh.
  # Returns [stdout, stderr, status].
  def run_item (path, stdin = '', env = {}, chdir = Dir.pwd)
    code = item(path)['command']
    code = "#!/bin/bash\n[[ -f \"${TM_SUPPORT_PATH}/lib/bash_init.sh\" ]] && . \"${TM_SUPPORT_PATH}/lib/bash_init.sh\"\n\n" + code unless code.start_with?('#!')
    env = {
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT' => File.join(BUNDLE, 'Support'),
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}",
      'LANG'              => 'en_US.UTF-8',
    }.merge(env)
    Tempfile.create('tm_command') do |f|
      f.write(code)
      f.close
      File.chmod(0700, f.path)
      out, err, status = Open3.capture3(env, [ f.path, f.path ], stdin_data: stdin, chdir: chdir)
      [ out, err, status ]
    end
  end

  def run_command (name, stdin = '', env = {}, chdir = Dir.pwd)
    out, err, status = run_item(File.join('Commands', name), stdin, env, chdir)
    assert status.success?, "#{name} failed (#{status.exitstatus}): #{err}"
    assert_empty err, name
    out
  end

  def run_drag_command (name, env = {}, chdir = Dir.pwd)
    out, err, status = run_item(File.join('DragCommands', name), '', env, chdir)
    assert status.success?, "#{name} failed (#{status.exitstatus}): #{err}"
    assert_empty err, name
    out
  end

  def write_script (dir, name, body)
    path = File.join(dir, name)
    File.write(path, body)
    File.chmod(0755, path)
    path
  end

  # ===============
  # = Text filters =
  # ===============

  def test_convert_to_entities
    assert_equal '&lt;p class=&quot;x&quot;&gt;caf&eacute; &amp; &euro; &#x2713; &#x27;&#x1F600;', run_command('Convert to HTML Entities.plist', %{<p class="x">café & € ✓ '😀})
  end

  def test_convert_to_entities_excluding_tags
    input = %{<?php echo "é"; ?><!-- é --><p class="é">café & 'x' &amp; &#233;</p>\n<custom>é</custom>}
    expected = %{<?php echo "é"; ?><!-- é --><p class="é">caf&eacute; &amp; &#x27;x&#x27; &amp; &#233;</p>\n&lt;custom&gt;&eacute;&lt;/custom&gt;}
    assert_equal expected, run_command('Convert to named entities excl tags.plist', input)
  end

  def test_decode_entities
    assert_equal %{<café> & € ✓ "x" &bogus;}, run_command('Decode HTML Entities.plist', '&lt;caf&eacute;&gt; &amp; &#8364; &#x2713; &quot;x&quot; &bogus;')
  end

  def test_url_escapes
    assert_equal 'caf%C3%A9%20a%2Bb%3Dc%26d', run_command('Convert Line : Selection to URL Escapes.plist', 'café a+b=c&d')
    assert_equal 'café a b=c&d', run_command('Decode Numeric URL Escapes in Line : Selection.plist', 'caf%C3%A9%20a+b=c&d')
  end

  def test_rot13
    out = run_command('Encrypt Line : Selection (ROT 13).tmCommand', "me@example.com \"hi\"\n")
    assert_includes out, %{"zr\\100rknzcyr\\056pbz \\"uv\\"\\n".replace(}
    assert out.start_with?('<script type="text/javascript">')
  end

  def test_show_web_preview
    assert_equal %{<base href="file://#{__FILE__}">\n<p>x</p>}, run_command('Show Web Preview.tmCommand', '<p>x</p>', 'TM_FILEPATH' => __FILE__)
    assert_equal '<p>x</p>', run_command('Show Web Preview.tmCommand', '<p>x</p>', 'TM_FILEPATH' => '/nonexistent')
  end

  # Expected results are what PHP 8’s strip_tags() returns.
  def test_strip_tags
    strip = ->(html) { run_command('Strip HTML tags.plist', html) }
    assert_equal 'Test paragraph. Other text', strip.('<p>Test paragraph.</p><!-- Comment --> <a href="#fragment">Other text</a>')
    assert_equal "café\n", strip.("<!DOCTYPE html>\n<html lang=\"fr\"><body class='a>b'>café</body></html>\n".sub("\n<html", '<html'))
    assert_equal 'if (a < b && c > d) x(); body{}', strip.('<script>if (a < b && c > d) x();</script> <style>body{}</style>')
    assert_equal '1 < 2 > 0', strip.('1 < 2 > 0')
    assert_equal 'xdone', strip.('x<?php echo "?>"; if (f()) { ?>done')
    assert_equal 'ab', strip.('a<?xml version="1.0"?>b')
    assert_equal 'ab', strip.('a<!-- <p> -- > -->b')
    assert_equal 'ab', strip.('a<div title="<b>">b')
    assert_equal 'ab', strip.('a<a <b>>b')
    assert_equal 'a', strip.('a<b')
    assert_equal 'é😀', strip.("é<br/>\0😀")
  end

  def test_strip_tags_allowed
    code = item('Commands/Strip HTML tags.plist')['command']
    assert_includes code, "ALLOWED = ''"
    Dir.mktmpdir do |dir|
      script = write_script(dir, 'strip', code.sub("ALLOWED = ''", "ALLOWED = '<p><a>'"))
      env = { 'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT, 'TM_BUNDLED_RUBY' => RbConfig.ruby, 'PATH' => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}" }
      out, err, status = Open3.capture3(env, script, stdin_data: '<p>Test paragraph.</p><!-- Comment --> <a href="#fragment">Other <b>text</b></a><P>x</P>< p>')
      assert status.success?, err
      assert_equal '<p>Test paragraph.</p> <a href="#fragment">Other text</a><P>x</P>< p>', out
    end
  end

  # ===============
  # = Tag helpers =
  # ===============

  def test_insert_close_tag
    doc = "<html>\n<body>\n<div class=\"a\"><p>Hello <br/><img src=x><!-- <span> --><b>x</b>\n"
    env = { 'TM_LINE_NUMBER' => '3', 'TM_LINE_INDEX' => doc.lines[2].chomp.length.to_s, 'TM_HTML_EMPTY_TAGS' => 'img|br' }
    assert_equal '</p>', run_command('Insert Close Tag.plist', doc, env)
    env['TM_LINE_INDEX'] = doc.lines[2].index('<p>').to_s
    assert_equal '</div>', run_command('Insert Close Tag.plist', doc, env)
    env['TM_LINE_NUMBER'], env['TM_LINE_INDEX'] = '2', '0'
    assert_equal '</html>', run_command('Insert Close Tag.plist', doc, env)
  end

  def test_insert_tag_pair
    html = { 'TM_HTML_EMPTY_TAGS' => 'br|img', 'TM_LINE_INDEX' => '3', 'TM_INPUT_START_LINE_INDEX' => '0' }
    assert_equal '<div>$1</div>', run_command('Insert Tag Pair.plist', 'div', html)
    assert_equal '<x:my-tag>$1</x:my-tag>', run_command('Insert Tag Pair.plist', 'x:my-tag', html.merge('TM_LINE_INDEX' => '8'))
    assert_equal '<br>', run_command('Insert Tag Pair.plist', 'br', html.merge('TM_LINE_INDEX' => '2'))
    assert_equal '<img $1 />', run_command('Insert Tag Pair.plist', 'img', html.merge('TM_XHTML' => ' /'))
    assert_equal '<${1:p}>$2</${1/\\s.*//}>', run_command('Insert Tag Pair.plist', '', html.merge('TM_LINE_INDEX' => '0'))
    # caret in the middle of a word: only the left part is the tag
    assert_equal '<em>$1</em>phasis', run_command('Insert Tag Pair.plist', 'emphasis', html.merge('TM_LINE_INDEX' => '2'))
  end

  def test_documentation_for_tag
    env = { 'TM_SCOPE_LEFT' => 'text.html.basic meta.tag.block.div.start.html', 'TM_SCOPE' => 'text.html.basic' }
    assert_equal "<meta http-equiv='Refresh' content='0;URL=https://developer.mozilla.org/en-US/docs/Web/HTML/Element/div'>\n", run_command('Documentation for Tag.plist', '', env)
    env = { 'TM_SCOPE_LEFT' => 'text.html.basic', 'TM_SCOPE' => 'text.html.basic meta.tag.inline.svg.circle.start.html' }
    assert_includes run_command('Documentation for Tag.plist', '', env), 'SVG/Element/circle'
  end

  def test_insert_entity
    Dir.mktmpdir do |dir|
      model = File.join(dir, 'model.plist')
      dialog = write_script(dir, 'dialog', <<~SH)
        #!/bin/sh
        [ "$1" = "-cm" ] && [ "$2" = "Insert Entity" ] || exit 1
        cat > "#{model}"
        cat <<'PLIST'
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>result</key><dict>
        <key>asEntity</key><true/>
        <key>returnArgument</key><array><dict><key>entity</key><string>eacute</string><key>char</key><string>é</string></dict></array>
        </dict></dict></plist>
        PLIST
      SH
      assert_equal '&eacute;', run_command('Insert Entity….plist', '', 'DIALOG' => dialog)
      sent = OSX::PropertyList.load(File.read(model))
      assert sent['insertAsEntity']
      assert_includes sent['entities'], { 'display' => 'eacute (é)', 'char' => 'é', 'entity' => 'eacute' }

      File.write(dialog, File.read(dialog).sub('<true/>', '<false/>'))
      assert_equal 'é', run_command('Insert Entity….plist', '', 'DIALOG' => dialog)

      File.write(dialog, "#!/bin/sh\ncat >/dev/null\necho '<plist version=\"1.0\"><dict/></plist>'\n")
      assert_equal '', run_command('Insert Entity….plist', '', 'DIALOG' => dialog)
    end
  end

  def test_validate_syntax_posts_page_to_validator
    Dir.mktmpdir do |dir|
      write_script(dir, 'curl', <<~SH)
        #!/bin/sh
        echo "<html><head><title>$*</title></head><body>"
        sed -e 's/</[/g'
        echo 'line <span class="x">3</span>, column <span>7</span></body></html>'
      SH
      out = run_command('Validate Syntax.tmCommand', "<p>x</p><?php echo 1; ?>\n", 'PATH' => "#{dir}:#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}")
      assert_includes out, '<head><base href="https://validator.w3.org/nu/"><title>-sF uploaded_file=@-;type=text/html https://validator.w3.org/nu/</title>'
      assert_includes out, '[p>x[/p>'
      refute_includes out, 'php'
      assert_includes out, '<a href="txmt://open?line=3&amp;column=8">line <span class="x">3</span>, column <span>7</span></a>'
    end
  end

  # =================
  # = Drag commands =
  # =================

  def test_drag_commands
    assert_equal '<link rel="stylesheet" href="css/print.css" media="print"$TM_XHTML>', run_drag_command('CSS Link.plist', 'TM_DROPPED_FILE' => 'css/print.css')
    assert_equal '<link rel="stylesheet" href="main.css"$TM_XHTML>', run_drag_command('CSS Link.plist', 'TM_DROPPED_FILE' => 'main.css')
    assert_equal ' href="a b.html"', run_drag_command('Insert Anchor href.tmDragCommand', 'TM_DROPPED_FILE' => 'a b.html', 'TM_SCOPE' => 'punctuation.definition.tag.end.html')
    assert_includes run_drag_command('Insert Audio.tmDragCommand', 'TM_DROPPED_FILE' => 'song.MP3'), '<source src="song.MP3" type="audio/mp3"${TM_XHTML}>'
    assert_includes run_drag_command('Insert Video.tmDragCommand', 'TM_DROPPED_FILE' => 'clip.mov'), 'type="video/quicktime"'
    assert_equal '<a href="docs/my page.v2.html" id="" title="${1:my page}">${1:my page}</a>', run_drag_command('Anchor Tag.plist', 'TM_DROPPED_FILE' => 'docs/my page.v2.html')
    assert_equal '<a href="README" id="" title="${1:README}">${1:README}</a>', run_drag_command('Anchor Tag.plist', 'TM_DROPPED_FILE' => 'README')
  end

  def test_wrap_each_line
    assert_equal "<${1:li}>one</${1/\\s.*//}>\n\t<${1:li}>t\\$o \\`x\\` \\\\ ü</${1/\\s.*//}>\n\n", run_command('Wrap Each Selected Line in Open:Close Tag.plist', "one\n\tt$o `x` \\ ü\n\n")
    assert_equal '<${1:li}>last</${1/\\s.*//}>', run_command('Wrap Each Selected Line in Open:Close Tag.plist', 'last')
  end

  # =============
  # = Templates =
  # =============

  def test_templates
    Dir.glob(File.join(BUNDLE, 'Templates', '*', 'info.plist')).sort.each do |info|
      dir = File.dirname(info)
      Dir.mktmpdir do |tmp|
        new_file = File.join(tmp, 'new.html')
        _out, err, status = run_item(info.delete_prefix(BUNDLE + '/'), '', { 'TM_NEW_FILE' => new_file, 'TM_NEW_FILE_BASENAME' => 'My Page', 'TM_FULLNAME' => 'Jöhn Doe', 'TM_DATE' => '2026-12-05' }, dir)
        assert status.success?, "#{File.basename(dir)}: #{err}"
        assert_empty err, File.basename(dir)
        html = File.read(new_file)
        assert_includes html, 'My Page', File.basename(dir)
        refute_match(/\$\{[^}]*\}/, html, File.basename(dir))
        assert_equal File.read(File.join(dir, 'index.html')).gsub(/\$\{([^}]*)\}/) { { 'TM_NEW_FILE_BASENAME' => 'My Page', 'TM_FULLNAME' => 'Jöhn Doe' }.fetch($1) { $1 == 'TM_DATE' ? html[/\d{4}-\d\d-\d\d/] : '' } }, html, File.basename(dir)

        # an existing file is left alone
        File.write(new_file, 'mine')
        run_item(info.delete_prefix(BUNDLE + '/'), '', { 'TM_NEW_FILE' => new_file }, dir)
        assert_equal 'mine', File.read(new_file)
      end
    end
  end

  def png (width, height)
    chunk = ->(type, data) { [ data.bytesize ].pack('N') + type + data + [ Zlib.crc32(type + data) ].pack('N') }
    raw = ("\0" + "\0\0\0" * width) * height
    "\x89PNG\r\n\x1A\n".b + chunk.('IHDR', [ width, height, 8, 2, 0, 0, 0 ].pack('NNCCCCC')) + chunk.('IDAT', Zlib::Deflate.deflate(raw)) + chunk.('IEND', '')
  end

  def test_image_tag
    skip 'sips not found' unless File.executable?('/usr/bin/sips')
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, 'img'))
      File.binwrite(File.join(dir, 'img', 'my_photo-1 & co.png'), png(3, 2))
      out = run_drag_command('Image Tag.plist', { 'TM_DROPPED_FILE' => 'img/my_photo-1 & co.png', 'TM_XHTML' => ' /' }, dir)
      assert_equal '<img src="img/my_photo-1 &amp; co.png" width="3" height="2" alt="${1:My Photo 1 &amp; Co}" />', out
      File.binwrite(File.join(dir, 'b.png'), png(1, 1))
      out = run_drag_command('Image Tag.plist', { 'TM_DROPPED_FILES' => "'img/my_photo-1 & co.png' b.png" }, dir)
      assert_equal %{<img src="img/my_photo-1 &amp; co.png" width="3" height="2" alt="${1:My Photo 1 &amp; Co}">\n<img src="b.png" width="1" height="1" alt="${2:B}">\n}, out
    end
  end

  # ============
  # = Browsers =
  # ============

  # osascript compiles the whole script first: a literal application name or
  # id is resolved then, so the command must not name a browser literally.
  def test_refresh_running_browsers_compiles
    code = item('Commands/Refresh Running Browsers.tmCommand')['command']
    assert code.start_with?('#!/usr/bin/env osascript')
    code.each_line do |line|
      next if line.strip.start_with?('--')
      refute_match(/application (?:id |file id )?"(?!System Events")/, line, 'browsers must only be named through variables')
    end
    %w[ com.apple.Safari com.apple.SafariTechnologyPreview com.google.Chrome com.google.Chrome.canary org.chromium.Chromium
        com.microsoft.edgemac com.brave.Browser company.thebrowser.Browser com.vivaldi.Vivaldi com.operasoftware.Opera org.mozilla.firefox ].each do |id|
      assert_includes code, %{"#{id}"}
    end
    refute_includes code, 'Finder'

    skip 'osacompile not found' unless File.executable?('/usr/bin/osacompile')
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'refresh.applescript'), code)
      out, status = Open3.capture2e('/usr/bin/osacompile', '-o', File.join(dir, 'refresh.scpt'), File.join(dir, 'refresh.applescript'))
      assert status.success?, out
    end
  end

  def test_open_document_in_running_browsers
    Dir.mktmpdir do |dir|
      log = File.join(dir, 'open.log')
      write_script(dir, 'ps', <<~SH)
        #!/bin/sh
        [ "$*" = "-x -o comm=" ] || exit 1
        cat <<'PS'
        /System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari
        /System/Cryptexes/App/usr/libexec/com.apple.Safari.History
        /Applications/Google Chrome Canary.app/Contents/MacOS/Google Chrome Canary
        /Applications/Google Chrome Canary.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Canary Helper (Renderer).app/Contents/MacOS/Google Chrome Canary Helper (Renderer)
        /Applications/Google Chrome Canary.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Canary Helper (Renderer).app/Contents/MacOS/Google Chrome Canary Helper (Renderer)
        /Applications/Firefox.app/Contents/MacOS/firefox
        /Applications/Firefox.app/Contents/MacOS/plugin-container.app/Contents/MacOS/plugin-container
        /Applications/OmniWeb.app/Contents/MacOS/OmniWeb
        /Applications/TextMate.app/Contents/MacOS/TextMate
        PS
      SH
      write_script(dir, 'open', "#!/bin/sh\nprintf '%s|' \"$@\" >> '#{log}'\necho >> '#{log}'\n")
      env = { 'PATH' => "#{dir}:#{BundleSupportTest::SUPPORT}/bin:/usr/bin:/bin", 'TM_FILEPATH' => '/Users/me/site/a b.html', 'TM_PROJECT_DIRECTORY' => '/Users/me/site' }
      run_command('Open Document in Running Browsers.tmCommand', '', env)
      assert_equal [
        "-g|-a|/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app|file:///Users/me/site/a b.html|\n",
        "-g|-a|/Applications/Google Chrome Canary.app|file:///Users/me/site/a b.html|\n",
        "-g|-a|/Applications/Firefox.app|file:///Users/me/site/a b.html|\n",
      ], File.readlines(log)

      File.delete(log)
      run_command('Open Document in Running Browsers.tmCommand', '', env.merge('TM_PROJECT_SITEURL' => 'http://example.com/'))
      assert_equal 3, File.readlines(log).size
      assert_includes File.read(log), "|http://example.com/a b.html|"
    end
  end

  # =======================
  # = Persistent includes =
  # =======================

  def test_update_includes
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'header.html'), "<h1 class=\"header\">#title#</h1>\n<p>#filename# #basename# #file_extension#</p>")
      File.write(File.join(dir, 'nested.html'), "[<!-- #tminclude \"header.html\" #title#='Nested' -->\n<!-- end tminclude -->]")
      write_script(dir, 'script.rb', "#!#{RbConfig.ruby}\nprint ARGV.map { |a| File.basename(a) }.join(',')\n")
      page = File.join(dir, 'page.html')
      doc = <<~HTML
        <!-- #tminclude "header.html" #title#="Home Page" -->
        old content
        <!-- end tminclude -->
        <!-- #tminclude "nested.html" -->
        <!-- end tminclude -->
        <!-- #tminclude "script.rb" #class#="huge" -->
        <!-- end tminclude -->
        <p>Size: #docsize# – ü</p>
      HTML
      File.write(page, doc)
      env = { 'TM_FILEPATH' => page, 'TM_DIRECTORY' => dir, 'TM_COMMENT_START' => '<!-- ', 'TM_COMMENT_END' => ' -->' }
      out = run_command('Update Includes.tmCommand', doc, env)
      expected = <<~HTML
        <!-- #tminclude "header.html" #title#="Home Page" -->
        <h1 class="header">Home Page</h1>
        <p>page.html page .html</p>
        <!-- end tminclude -->
        <!-- #tminclude "nested.html" -->
        [<h1 class="header">Nested</h1>
        <p>page.html page .html</p>]
        <!-- end tminclude -->
        <!-- #tminclude "script.rb" #class#="huge" -->
        page.html,class,huge
        <!-- end tminclude -->
        <p>Size: #docsize# – ü</p>
      HTML
      expected = expected.sub('#docsize#', (expected.bytesize - '#docsize#'.size + 3).to_s)
      assert_equal expected, out
      assert_equal out.bytesize.to_s, out[/Size: (\d+)/, 1]

      out, err, status = run_item('Commands/Update Includes.tmCommand', "#dont_update#\n" + doc, env)
      assert_equal 206, status.exitstatus, err
      assert_equal 'This document cannot be updated because it is protected.', out

      out, _, status = run_item('Commands/Update Includes.tmCommand', "<!-- #tminclude \"missing.html\" -->\n<!-- end tminclude -->\n", env)
      assert_equal 206, status.exitstatus
      assert_equal 'Could not find file: missing.html', out
    end
  end

  def test_placeholders
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'inc.html'), '#yearnum#|#generator#|#organization_name#|#modifieddate %Y#|#unknown#')
      page = File.join(dir, 'page.html')
      doc = "<!-- #tminclude \"inc.html\" -->\n<!-- end tminclude -->\n"
      File.write(page, doc)
      out = run_command('Update Includes.tmCommand', doc, 'TM_FILEPATH' => page, 'TM_DIRECTORY' => dir, 'TM_COMMENT_START' => '<!-- ', 'TM_COMMENT_END' => ' -->', 'TM_ORGANIZATION_NAME' => 'ACME')
      year = Time.now.year
      assert_equal "<!-- #tminclude \"inc.html\" -->\n#{year}|TextMate|ACME|#{File.mtime(page).year}|#unknown#\n<!-- end tminclude -->\n", out
    end
  end

  def test_update_project_and_add_include_load
    %w[ Update\ Project.tmCommand Persistent\ Include.tmCommand Open\ Document\ in\ Running\ Browsers.tmCommand ].each do |name|
      code = item(File.join('Commands', name))['command']
      assert code.start_with?('#!/usr/bin/env tmruby'), name
    end
    out, err, status = BundleSupportTest.ruby(<<~RUBY)
      require #{File.join(BUNDLE, 'Support', 'tminclude.rb').inspect}
      inc = TextMate::Includes.instance
      %i[ process_persistent_includes process_persistent_includes_for_project include_command ].each { |m| raise m.to_s unless inc.respond_to?(m) }
      print 'ok'
    RUBY
    assert status.success?, err
    assert_equal 'ok', out
  end

  # ========
  # = Tidy =
  # ========

  def tidy_env (tidy)
    { 'TM_TIDY' => tidy, 'TM_TAB_SIZE' => '2', 'TM_SOFT_TABS' => 'YES' }
  end

  def system_tidy
    ENV['PATH'].split(':').map { |dir| File.join(dir, 'tidy') }.find { |path| File.executable?(path) } or skip 'tidy not found'
  end

  # Warnings are shown with $DIALOG; the fake one records the model.
  def test_tidy_selection_with_warnings
    tidy = system_tidy
    Dir.mktmpdir do |dir|
      model = File.join(dir, 'model')
      dialog = write_script(dir, 'dialog', "#!/bin/sh\necho \"$@\" > '#{model}'\n")
      out = run_command('Tidy.plist', "<p>café<b>bold</p>", tidy_env(tidy).merge('TM_SELECTED_TEXT' => '<p>café<b>bold</p>', 'DIALOG' => dialog))
      assert_match %r{\A<p>\n\s+café<b>bold</b>\n</p>\n\z}, out
      args = File.read(model)
      assert_includes args, 'SimpleNotificationWindow.nib'
      assert_includes args, 'Tidy Warnings'
      assert_match %r{line 1 column \d+ - Warning: missing &lt;/b&gt;}, args
      refute_includes args, 'missing &lt;!DOCTYPE&gt;'
    end
  end

  def test_tidy_document
    tidy = system_tidy
    out = run_command('Tidy.plist', "<!DOCTYPE html>\n<html><head><title>t</title></head><body><p>café</p></body></html>", tidy_env(tidy))
    assert_includes out, "<html>\n  <head>\n"
    assert_includes out, 'café'
  end

  def test_tidy_with_fake_tidy_html5
    Dir.mktmpdir do |dir|
      log = File.join(dir, 'args')
      tidy = write_script(dir, 'tidy', <<~SH)
        #!/bin/sh
        if [ "$1" = "-v" ]; then echo "HTML Tidy for Apple macOS version 5.8.0"; exit 0; fi
        echo "$@" > "#{log}"
        cat
      SH
      assert_equal 'input', run_command('Tidy.plist', 'input', tidy_env(tidy).merge('TM_SOFT_TABS' => 'NO'))
      args = File.read(log)
      assert_includes args, '--doctype html5'
      assert_includes args, '--keep-tabs yes'
      assert_includes args, '--indent-with-tabs yes'
      assert_includes args, '--tab-size 2 --indent-spaces 2'
      refute_includes args, '--show-body-only'
      refute_match(%r{--error-file /tmp/tm_tidy_errors}, args)

      File.write(tidy, File.read(tidy).sub('version 5.8.0', 'released on 31 October 2006'))
      run_command('Tidy.plist', 'input', tidy_env(tidy).merge('TM_SOFT_TABS' => 'NO', 'TM_SELECTED_TEXT' => 'input'))
      args = File.read(log)
      refute_includes args, 'html5'
      refute_includes args, 'tabs'
      assert_includes args, '--show-body-only yes'
    end
  end

  def test_tidy_errors
    Dir.mktmpdir do |dir|
      tidy = write_script(dir, 'tidy', <<~SH)
        #!/bin/sh
        [ "$1" = "-v" ] && exit 0
        echo "line 1 column 1 - Error: <bogus> is not recognized!" > "$2"
        exit 2
      SH
      _, err, status = run_item('Commands/Tidy.plist', '<bogus>', tidy_env(tidy))
      assert_equal 206, status.exitstatus
      assert_equal "Errors: line 1 column 1 - Error: <bogus> is not recognized!\n", err
      refute Dir.glob(File.join(Dir.tmpdir, 'tm_tidy_errors*')).any? { |f| File.mtime(f) > Time.now - 5 }, 'error file is removed'
    end

    _, err, status = run_item('Commands/Tidy.plist', 'x', tidy_env('/nonexistent/tidy'))
    assert_equal 206, status.exitstatus
    assert_match(/Cannot run/, err)
  end
end
