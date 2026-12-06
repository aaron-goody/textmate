require_relative 'helper'
require 'tmpdir'
require 'fileutils'
require 'zlib'
require 'json'
require_relative 'fake_http'

# Runs the Objective-C bundle’s Ruby-based commands the way TextMate does:
# command text as an executable script, Bundle Support’s bin on PATH,
# TM_BUNDLED_RUBY set. Commands that end in a completion popup or menu are
# exercised with input that has a single candidate.
class TestObjectiveCBundle < Minitest::Test
  BUNDLE  = File.join(BundlesTest::DIR, 'Objective-C.tmbundle')
  SUPPORT = File.join(BUNDLE, 'Support')

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @bin = File.join(@dir, 'bin')
    Dir.mkdir(@bin)
    File.write(File.join(@bin, 'pbpaste'), "#!/bin/sh\ncat '#{@dir}/clipboard'\n")
    File.chmod(0755, File.join(@bin, 'pbpaste'))
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def env (extra = {})
    {
      'PATH'              => "#{@bin}:#{File.join(BundleSupportTest::SUPPORT, 'bin')}:#{ENV['PATH']}",
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_BUNDLE_SUPPORT' => SUPPORT,
      'HOME'              => @dir,
    }.merge(extra)
  end

  def run_command (file, stdin: '', env: {})
    item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', file)))
    script = File.join(@dir, 'command')
    code = item['command']
    code = "#!/bin/bash\n. \"$TM_SUPPORT_PATH/lib/bash_init.sh\"\n#{code}" unless code.start_with?('#!')
    File.write(script, code)
    File.chmod(0755, script)
    Open3.capture3(env(env), script, stdin_data: stdin, chdir: @dir)
  end

  def assert_output (expected, file, **opts)
    out, err, status = run_command(file, **opts)
    assert status.success?, "exit #{status.exitstatus}: #{err}"
    assert_empty err
    assert_equal expected, out
  end

  # Caret at the end of TM_CURRENT_LINE (TM_LINE_INDEX counts bytes).
  def caret_at_end (line, extra = {})
    { 'TM_CURRENT_LINE' => line, 'TM_LINE_INDEX' => line.bytesize.to_s }.merge(extra)
  end

  # ==================
  # = Text commands =
  # ==================

  def test_toggle_import
    assert_output 'include', 'Toggle Import : Include Keyword.tmCommand', stdin: 'import'
    assert_output 'import',  'Toggle Import : Include Keyword.tmCommand', stdin: 'include'
  end

  def test_delete_outer_method
    assert_output '[foo bar]', 'Delete Outer Method.tmCommand', stdin: '[[foo bar] baz:1]'
  end

  def test_format_method_signature
    assert_output "- (void)setFoo:(id)aFoo\n           bar:(int)aBar\n", 'Format Method Signature.plist',
      stdin: "- (void)setFoo:(id)aFoo bar:(int)aBar\n"
  end

  def test_insert_nslog
    doc = "@implementation Foo\n- (void)setRect:(NSRect)aRect name:(NSString*)aName count:(NSUInteger)n\n{\n\tlogm\n}\n"
    assert_output 'NSLog(@"[%@ setRect:%@ name:%@ count:%lu]", [self class], NSStringFromRect(aRect), aName, n);',
      'Insert NSLog() for current method.tmCommand', stdin: doc, env: { 'TM_LINE_NUMBER' => '4' }
  end

  def test_insert_call_to_super
    doc = "@implementation Foo\n- (id)initWithFrame:(NSRect)frame style:(int)style\n{\n\t\n}\n"
    assert_output '[super initWithFrame:${1:frame} style:${2:style}];', 'Insert Call to Super.plist',
      stdin: doc, env: { 'TM_LINE_NUMBER' => '4', 'TM_LINE_INDEX' => '1' }
    doc = "@implementation Foo\n- (void)dealloc\n{\n\t[\n}\n"
    assert_output 'super dealloc]', 'Insert Call to Super.plist',
      stdin: doc, env: { 'TM_LINE_NUMBER' => '4', 'TM_LINE_INDEX' => '2' }
  end

  def test_wrap_in_alloc_init
    assert_output 'foo = [[NSString alloc] init$1];', 'Wrap in [[alloc] init] (alloc).plist',
      stdin: 'foo = NSString ', env: { 'TM_LINE_INDEX' => '15' }
    # TM_LINE_INDEX counts bytes, the line is UTF-8
    assert_output 'ü = [[NSString alloc] init$1] // x', 'Wrap in [[alloc] init] (alloc).plist',
      stdin: 'ü = NSString  // x', env: { 'TM_LINE_INDEX' => '14' }
  end

  def test_reflow_method_call
    line = '[obj setObject:value forKey:key];'
    assert_output "[obj setObject:value\n        forKey:key];", 'Reflow Method Call.tmCommand',
      stdin: line, env: { 'TM_LINE_NUMBER' => '1', 'TM_INPUT_START_LINE' => '1', 'TM_LINE_INDEX' => '10',
        'TM_INPUT_START_LINE_INDEX' => '0', 'TM_INPUT_START_COLUMN' => '1', 'TM_CURRENT_LINE' => line }
  end

  # Caret on the second line of the input, after non-ASCII text.
  def test_reflow_method_call_multiple_lines
    input = "[obj setObject:@\"é\" forKey:key\n   withOptions:[a b:c d:e]];"
    env = { 'TM_LINE_NUMBER' => '2', 'TM_INPUT_START_LINE' => '1', 'TM_LINE_INDEX' => '5',
      'TM_INPUT_START_LINE_INDEX' => '0', 'TM_INPUT_START_COLUMN' => '1', 'TM_CURRENT_LINE' => "   withOptions:[a b:c d:e]];" }
    assert_output "[obj setObject:@\"é\"\n        forKey:key\n   withOptions:[a b:c d:e]];", 'Reflow Method Call.tmCommand',
      stdin: input, env: env
    # caret inside the inner call
    assert_output "[obj setObject:@\"é\" forKey:key\n   withOptions:[a b:c\n                  d:e]];", 'Reflow Method Call.tmCommand',
      stdin: input, env: env.merge('TM_LINE_INDEX' => '20')
  end

  def test_paste_selector
    File.write(File.join(@dir, 'clipboard'), "- (void)setObject:(id)anObject forKey:(id <NSCopying>)aKey;\nsecond line\n")
    assert_output 'setObject:forKey:', 'Paste selector.tmCommand'
    File.write(File.join(@dir, 'clipboard'), "+ (NSString *)stringWithFormat:(NSString *)format, ...\n")
    assert_output 'stringWithFormat:,...', 'Paste selector.tmCommand'
    File.write(File.join(@dir, 'clipboard'), "-(BOOL) isEmpty ;")
    assert_output 'isEmpty', 'Paste selector.tmCommand'
  end

  # The template fills in ${VARIABLES} from the environment (unset ones are left empty).
  def test_singleton_template
    template = File.join(BUNDLE, 'Templates', 'Singleton')
    code = OSX::PropertyList.load(File.binread(File.join(template, 'info.plist')))['command']
    new_file = File.join(@dir, 'MyThing.m')
    vars = { 'TM_NEW_FILE' => new_file, 'TM_NEW_FILE_DIRECTORY' => @dir, 'TM_NEW_FILE_BASENAME' => 'MyThing', 'TM_FULLNAME' => 'Jöhn Doe', 'TM_ORGANIZATION_NAME' => nil, 'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT }
    _out, err, status = Open3.capture3(env(vars), '/bin/bash', '-c', code, chdir: template)
    assert status.success?, err
    assert_empty err
    year = Time.now.year.to_s
    [ [ 'class_in.mm', new_file ], [ 'header_in.h', File.join(@dir, 'MyThing.h') ] ].each do |src, dst|
      expected = File.read(File.join(template, src)).gsub(/\$\{(\w+)\}/) { { 'TM_NEW_FILE_BASENAME' => 'MyThing', 'TM_FULLNAME' => 'Jöhn Doe', 'TM_YEAR' => year }.fetch($1) { $1 == 'TM_DATE' ? '%DATE%' : '' } }
      actual = File.read(dst).sub(/\d{4}-\d\d-\d\d/, '%DATE%')
      assert_equal expected, actual, src
    end
  end

  def test_paste_implementation
    File.write(File.join(@dir, 'clipboard'), "- (BOOL)isFoo;\n- (void)setBar:(NSString *)bar;\n")
    assert_output "- (BOOL)isFoo;\n- (void)setBar:(NSString*)bar;\n", 'Paste Implementation : Interface.tmCommand',
      env: { 'TM_SCOPE' => 'source.objc meta.interface-or-protocol.objc', 'TM_C_POINTER' => '* ' }
    assert_output "- (BOOL)isFoo\n{\n\treturn ${1:Y}${1/^(?:(Y)|(N)|.*)/(?1:ES:(?2:O))/};\n}\n\n- (void)setBar:(NSString *)bar\n{\n}\n",
      'Paste Implementation : Interface.tmCommand', env: { 'TM_SCOPE' => 'source.objc meta.implementation.objc' }
  end

  # =================
  # = Start bracket =
  # =================

  def bracket (line, caret = line.bytesize)
    out, err, status = run_command('Insert Matching Start Bracket.tmCommand',
      env: { 'TM_CURRENT_LINE' => line, 'TM_LINE_INDEX' => caret.to_s })
    assert_equal 204, status.exitstatus, err unless status.success?
    assert_empty err
    out
  end

  def test_insert_matching_start_bracket
    assert_equal '[foo bar]$0', bracket('foo bar')
    assert_equal '\tx = [[NSString alloc] init]$0;'.gsub('\t', "\t"), bracket("\tx = [NSString alloc] init;", "\tx = [NSString alloc] init".size)
    assert_equal ']$0', bracket('')
  end

  def test_insert_matching_start_bracket_after_non_ascii
    line = 'NSLog(@"çå", foo bar'
    assert_equal 'NSLog(@"çå", [foo bar]$0', bracket(line)
  end

  # ===============
  # = Completion =
  # ===============

  def test_method_signature_completion
    out, err, status = run_command('Cocoa Method Signature Completion.tmCommand',
      env: { 'TM_CURRENT_LINE' => '- applicationDidFinishLaunching', 'TM_SCOPE' => 'source.objc meta.scope.implementation.objc' })
    assert status.success?, err
    assert_equal "- (void)applicationDidFinishLaunching:(NSNotification *)${1:aNotification}\n{$0\n}", out
  end

  def test_completion_inside_brackets_class_method
    line = '[NSString stringByAppendingPathC]'
    out, err, status = run_command('Cocoa Context.tmCommand', stdin: line,
      env: { 'TM_SCOPE' => 'source.objc meta.bracketed.objc', 'TM_CURRENT_LINE' => line, 'TM_LINE_INDEX' => '32',
        'TM_LINE_NUMBER' => '1', 'TM_INPUT_START_LINE' => '1', 'TM_INPUT_START_LINE_INDEX' => '0' })
    assert status.success?, err
    assert_equal '[NSString stringByAppendingPathComponent:${1:NSString *}$0]', out
  end

  def test_completion_inside_brackets_receiver
    line = 'x = [NSMutableAttri]'
    out, err, status = run_command('Cocoa Context.tmCommand', stdin: '[NSMutableAttri]',
      env: { 'TM_SCOPE' => 'source.objc meta.bracketed.objc', 'TM_CURRENT_LINE' => line, 'TM_LINE_INDEX' => '19',
        'TM_LINE_NUMBER' => '1', 'TM_INPUT_START_LINE' => '1', 'TM_INPUT_START_LINE_INDEX' => '4' })
    assert status.success?, err
    assert_equal '[NSMutableAttributedString$0]', out
  end

  def test_completion_fallback
    line = '  NSRectFromStri'
    out, err, status = run_command('Cocoa Function Completion.tmCommand',
      env: caret_at_end(line, 'TM_SCOPE' => 'source.objc meta.scope.implementation.objc meta.function-with-body.objc meta.block.c'))
    assert status.success?, err
    assert_equal 'ng(${1:NSString * aString})$0', out
  end

  def test_completion_inside_selector
    line = '@selector(stringByAppendingPathC)'
    out, err, status = run_command('Completion: Inside @selector.tmCommand', stdin: line,
      env: { 'TM_CURRENT_LINE' => line, 'TM_LINE_INDEX' => '32', 'TM_LINE_NUMBER' => '1',
        'TM_INPUT_START_LINE' => '1', 'TM_INPUT_START_LINE_INDEX' => '0' })
    assert status.success?, err
    assert_equal '@selector(stringByAppendingPathComponent:$0)', out
  end

  def test_no_completion
    _, err, status = run_command('Cocoa Function Completion.tmCommand',
      env: caret_at_end('  zzqqxx', 'TM_SCOPE' => 'source.objc'))
    assert_equal 206, status.exitstatus
    assert_match(/No completion available\z/, err)
    refute_match(/zgrep|No such file/, err)
  end

  # C library functions come from the C bundle next to this one (TM_C_BUNDLE_SUPPORT is not set by TextMate).
  def test_c_library_completion
    out, err, status = run_command('Cocoa Function Completion.tmCommand',
      env: caret_at_end('  strncasec', 'TM_SCOPE' => 'source.objc meta.function-with-body.objc meta.block.c'))
    assert status.success?, err
    refute_match(/zgrep|No such file/, err)
    assert_match(/\Amp\(/, out)
  end

  # ==================
  # = Index headers =
  # ==================

  def test_generate_index
    project = File.join(@dir, 'project')
    Dir.mkdir(project)
    File.write(File.join(project, 'Foo.h'), <<~OBJC)
      // © 2024 – not ASCII
      @interface Foo : NSView
      - (void)setBar:(NSString*)bar count:(int)n;
      + (Foo *)sharedFoo;
      @end
    OBJC
    out, err, status = run_command('Generate Index.tmCommand', env: { 'TM_PROJECT_DIRECTORY' => project })
    assert status.success?, err
    assert_match(/indexing complete/, out)
    methods = Zlib::GzipReader.open(File.join(project, '.methods.TM_Completions.txt.gz'), &:read)
    assert_equal "setBar:count:\tNA\tCl\tFoo\tim\tvoid\tNSString *\tint\nsharedFoo\tNA\tCl\tFoo\tcm\tFoo *", methods
    classes = Zlib::GzipReader.open(File.join(project, '.classes.TM_Completions.txt.gz'), &:read)
    assert_equal "Foo\tFoo:NSView", classes
  end

  # ==================
  # = Documentation =
  # ==================

  # Navigator indexes as served by developer.apple.com/tutorials/data/index/«framework».
  APPKIT_INDEX = {
    'interfaceLanguages' => {
      'swift' => [ { 'title' => 'NSView', 'path' => '/documentation/appkit/nsview', 'type' => 'class' } ],
      'occ'   => [ { 'title' => 'AppKit', 'path' => '/documentation/appkit', 'type' => 'module', 'children' => [
        { 'title' => 'Views', 'type' => 'groupMarker' },
        { 'title' => 'NSView', 'path' => '/documentation/appkit/nsview', 'type' => 'class', 'children' => [
          { 'title' => '- initWithFrame:', 'path' => '/documentation/appkit/nsview/init(frame:)', 'type' => 'method' },
          { 'title' => 'View Hierarchy', 'path' => '/documentation/appkit/view-hierarchy', 'type' => 'collection', 'children' => [
            { 'title' => '- addSubview:', 'path' => '/documentation/appkit/nsview/addsubview(_:)', 'type' => 'method' },
          ] },
        ] },
        { 'title' => 'NSControl', 'path' => '/documentation/appkit/nscontrol', 'type' => 'class', 'children' => [
          { 'title' => '- initWithFrame:', 'path' => '/documentation/appkit/nscontrol/init(frame:)', 'type' => 'method' },
        ] },
        { 'title' => 'NSRectFill', 'path' => '/documentation/appkit/nsrectfill', 'type' => 'func' },
      ] } ],
    },
  }
  FOUNDATION_INDEX = { 'interfaceLanguages' => { 'occ' => [ { 'title' => 'Foundation', 'path' => '/documentation/foundation', 'type' => 'module', 'children' => [
    { 'title' => 'NSString', 'path' => '/documentation/foundation/nsstring', 'type' => 'class' },
  ] } ] } }

  def start_docs_server (status: 200)
    @docs = FakeHTTPServer.new do |req|
      index = { '/tutorials/data/index/appkit' => APPKIT_INDEX, '/tutorials/data/index/foundation' => FOUNDATION_INDEX }[req.path]
      if status != 200 then [ status, {}, 'error' ]
      elsif index      then [ 200, { 'Content-Type' => 'application/json' }, JSON.generate(index) ]
      else                  [ 404, {}, 'not found' ]
      end
    end
  end

  def docs_env (extra = {})
    write_dialog
    { 'TM_APPLE_DOCUMENTATION_URL' => @docs.url, 'DIALOG' => File.join(@bin, 'dialog'), 'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT }.merge(extra)
  end

  # $DIALOG menu picks item MENU_CHOICE (none if unset) and logs the menu.
  def write_dialog
    File.write(File.join(@bin, 'dialog'), <<~SH)
      #!/bin/sh
      [ "$1" = menu ] && printf '%s' "$3" > '#{@dir}/menu'
      [ -n "$MENU_CHOICE" ] && printf '<plist version="1.0"><dict><key>url</key><string>%s</string></dict></plist>' "$MENU_CHOICE"
      exit 0
    SH
    File.chmod(0755, File.join(@bin, 'dialog'))
  end

  def assert_redirect (url, out, status, err)
    assert_equal 205, status.exitstatus, err
    assert_empty err
    assert_equal "<meta http-equiv='Refresh' content='0;URL=#{url}'>", out
  end

  def docs_requests
    @docs.requests.map(&:path)
  end

  def test_documentation_for_word_class
    start_docs_server
    out, err, status = run_command('Lookup Cocoa Class.plist', env: docs_env('TM_CURRENT_WORD' => 'NSView'))
    assert_redirect "#{@docs.url}/documentation/appkit/nsview", out, status, err
    assert_equal [ '/tutorials/data/index/appkit' ], docs_requests # framework from CocoaClassesWithFramework
    assert_match(/\ATextMate-Objective-C\//, @docs.requests.first.headers['user-agent'])
    assert File.exist?(File.join(@dir, 'Library/Caches/com.macromates.TextMate/AppleDocumentation/appkit.tsv'))

    # Cached: no new requests.
    out, err, status = run_command('Lookup Cocoa Class.plist', env: docs_env('TM_SELECTED_TEXT' => 'NSControl'))
    assert_redirect "#{@docs.url}/documentation/appkit/nscontrol", out, status, err
    assert_equal 1, docs_requests.size
  ensure
    @docs&.stop
  end

  def test_documentation_for_word_default_frameworks
    start_docs_server
    out, err, status = run_command('Lookup Cocoa Class.plist', env: docs_env('TM_CURRENT_WORD' => 'NSRectFill'))
    assert_redirect "#{@docs.url}/documentation/appkit/nsrectfill", out, status, err
    assert_equal [ '/tutorials/data/index/appkit', '/tutorials/data/index/foundation' ], docs_requests.sort
  ensure
    @docs&.stop
  end

  def test_documentation_for_word_not_found_searches
    start_docs_server
    out, err, status = run_command('Lookup Cocoa Class.plist', env: docs_env('TM_CURRENT_WORD' => 'NSNoSuchThing'))
    assert_redirect "#{@docs.url}/search/?q=NSNoSuchThing", out, status, err
  ensure
    @docs&.stop
  end

  def test_documentation_uses_stale_cache_when_offline
    start_docs_server
    run_command('Lookup Cocoa Class.plist', env: docs_env('TM_CURRENT_WORD' => 'NSView'))
    cache = File.join(@dir, 'Library/Caches/com.macromates.TextMate/AppleDocumentation/appkit.tsv')
    File.utime(Time.now - 30 * 86400, Time.now - 30 * 86400, cache)
    @docs.stop
    start_docs_server(status: 503)
    out, err, status = run_command('Lookup Cocoa Class.plist', env: docs_env('TM_CURRENT_WORD' => 'NSView'))
    assert_redirect "#{@docs.url}/documentation/appkit/nsview", out, status, err
    assert_equal [ '/tutorials/data/index/appkit' ], docs_requests
  ensure
    @docs&.stop
  end

  def test_documentation_for_selector
    start_docs_server
    out, err, status = run_command('Documentation for Selector.tmCommand', stdin: '[view addSubview:[NSView new]]', env: docs_env)
    assert_redirect "#{@docs.url}/documentation/appkit/nsview/addsubview(_:)", out, status, err
  ensure
    @docs&.stop
  end

  def test_documentation_for_selector_menu
    start_docs_server
    url = "#{@docs.url}/documentation/appkit/nscontrol/init(frame:)"
    out, err, status = run_command('Documentation for Selector.tmCommand', stdin: '[[NSControl alloc] initWithFrame:r]', env: docs_env('MENU_CHOICE' => url))
    assert_redirect url, out, status, err
    titles = OSX::PropertyList.load(File.read(File.join(@dir, 'menu'))).map { |item| item['title'] }
    assert_equal [ 'NSControl - initWithFrame:', 'NSView - initWithFrame:' ], titles

    _, err, status = run_command('Documentation for Selector.tmCommand', stdin: '[[NSControl alloc] initWithFrame:r]', env: docs_env)
    assert_equal 200, status.exitstatus, err # menu dismissed
  ensure
    @docs&.stop
  end

  def test_documentation_for_word_cxx
    start_docs_server
    out, err, status = run_command('Lookup Cocoa Class.plist', env: docs_env('TM_CURRENT_WORD' => 'accumulate'))
    assert_redirect 'https://en.cppreference.com/index.php?search=std%3A%3Aaccumulate', out, status, err
  ensure
    @docs&.stop
  end
end
