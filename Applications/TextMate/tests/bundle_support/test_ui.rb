require_relative 'helper'
require 'tmpdir'
require 'fileutils'
require BundleSupportTest.lib('ui.rb')

# TextMate::UI talks to TextMate’s Dialog2 plug-in through "$DIALOG". We can’t
# show real panels here, so $DIALOG points at a fake tm_dialog2 that records
# its arguments and standard input and prints a canned reply in the format
# Dialog2 uses (an XML property list, see PlugIns/dialog/Commands/*.mm).
class TestUI < Minitest::Test
  PLIST_HEADER = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
  XML

  # What filepanel.mm prints when the panel is cancelled: an empty dictionary.
  CANCELLED = PLIST_HEADER + "<dict/>\n</plist>\n"

  def setup
    @dir = Dir.mktmpdir('test_ui')
    @saved_dialog = ENV['DIALOG']
    ENV['DIALOG'] = File.join(@dir, 'tm_dialog2')
    File.write(ENV['DIALOG'], <<~SH)
      #!/bin/sh
      for arg in "$@"; do printf '%s\\0' "$arg"; done > "#{@dir}/argv"
      cat > "#{@dir}/stdin"
      cat "#{@dir}/reply"
    SH
    File.chmod(0755, ENV['DIALOG'])
    reply(CANCELLED)
  end

  def teardown
    ENV['DIALOG'] = @saved_dialog
    FileUtils.rm_rf(@dir)
  end

  def reply (plist)
    File.write(File.join(@dir, 'reply'), plist)
  end

  # Reply the way filepanel.mm does after the user picked +paths+.
  def reply_paths (*paths)
    xml = PLIST_HEADER + "<dict>\n"
    xml << "\t<key>path</key>\n\t<string>#{paths.first}</string>\n" if paths.size == 1
    xml << "\t<key>paths</key>\n\t<array>\n"
    paths.each { |path| xml << "\t\t<string>#{path}</string>\n" }
    xml << "\t</array>\n</dict>\n</plist>\n"
    reply(xml)
  end

  def argv
    File.read(File.join(@dir, 'argv')).split("\0")
  end

  def stdin
    File.read(File.join(@dir, 'stdin'))
  end

  # Turn the recorded argv (after the command) into a hash, like CLIProxy does.
  def options
    args, res = argv.drop(1), {}
    until args.empty?
      key = args.shift.delete_prefix('--')
      value = args.shift
      value = args.shift if value == '--'
      res[key] = value
    end
    res
  end

  # ================
  # = request_file =
  # ================

  def test_request_file_defaults
    reply_paths('/tmp/a file.txt')
    assert_equal [ '/tmp/a file.txt' ], TextMate::UI.request_file
    assert_equal [ 'filepanel', '--title', 'Select File' ], argv
    assert_empty stdin, 'Dialog2 must not get our stdin (it reads it as parameters)'
  end

  def test_request_file_maps_options
    reply_paths('/tmp/x.rb')
    TextMate::UI.request_file(:title => 'Pick', :prompt => 'Choose a script', :button1 => 'Use',
      :default => 'x.rb', :directory => '~/Desktop', :extensions => [ 'rb', '.py' ], :show_hidden => true)
    opts = options
    assert_equal 'filepanel', argv.first
    assert_equal 'Pick', opts['title']
    assert_equal 'Choose a script', opts['message']
    assert_equal 'Use', opts['prompt']
    assert_equal 'x.rb', opts['filename']
    assert_equal File.expand_path('~/Desktop'), opts['defaultDirectory']
    assert_equal [ 'rb', 'py' ], Plist.parse_xml(opts['allowedFileTypes'])
    assert_equal '1', opts['showsHiddenFiles']
    refute opts.key?('allowsMultipleSelection')
    refute opts.key?('canChooseFiles')
  end

  def test_request_file_option_aliases
    reply_paths('/tmp/x.txt')
    TextMate::UI.request_file(:with_directory => '/tmp', :with_extensions => 'txt', :filename => 'x.txt')
    opts = options
    assert_equal File.expand_path('/tmp'), opts['defaultDirectory']
    assert_equal [ 'txt' ], Plist.parse_xml(opts['allowedFileTypes'])
    assert_equal 'x.txt', opts['filename']
  end

  def test_request_file_ignores_empty_options
    reply_paths('/tmp/x')
    TextMate::UI.request_file(:prompt => '', :default => '', :directory => nil)
    assert_equal [ 'filepanel', '--title', 'Select File' ], argv
  end

  def test_request_file_only_directories
    reply_paths('/Users')
    assert_equal [ '/Users' ], TextMate::UI.request_file(:only_directories => true)
    opts = options
    assert_equal '0', opts['canChooseFiles']
    assert_equal '1', opts['canChooseDirectories']
  end

  def test_request_file_escapes_values_that_look_like_options
    reply_paths('/tmp/x')
    TextMate::UI.request_file(:title => '--title', :prompt => '-n')
    assert_equal [ 'filepanel', '--title', '--', '--title', '--message', '-n' ], argv
  end

  def test_request_file_cancel
    assert_nil TextMate::UI.request_file
  end

  def test_request_file_cancel_without_output
    reply('')
    assert_nil TextMate::UI.request_file
  end

  def test_request_file_block
    reply_paths('/tmp/x')
    assert_equal '/tmp/x!', TextMate::UI.request_file { |paths| paths.first + '!' }
  end

  def test_request_file_block_cancel
    called = false
    assert_raises(SystemExit) { TextMate::UI.request_file { called = true } }
    refute called
  end

  # =================
  # = request_files =
  # =================

  def test_request_files
    reply_paths('/tmp/a', '/tmp/b')
    assert_equal [ '/tmp/a', '/tmp/b' ], TextMate::UI.request_files(:prompt => 'Pick some')
    opts = options
    assert_equal 'Select File(s)', opts['title']
    assert_equal 'Pick some', opts['message']
    assert_equal '1', opts['allowsMultipleSelection']
  end

  def test_request_files_single_selection_is_still_an_array
    reply_paths('/tmp/a')
    assert_equal [ '/tmp/a' ], TextMate::UI.request_files
  end

  def test_request_files_cancel
    assert_nil TextMate::UI.request_files
    assert_raises(SystemExit) { TextMate::UI.request_files { flunk } }
  end

  # ==========================
  # = other Dialog2 commands =
  # ==========================

  def test_alert
    reply(PLIST_HEADER + "<dict>\n\t<key>buttonClicked</key>\n\t<integer>1</integer>\n</dict>\n</plist>\n")
    assert_equal 'No', TextMate::UI.alert(:warning, 'Title', 'Body', 'Yes', 'No')
    assert_equal [ 'alert', '--alertStyle', 'warning', '--title', 'Title', '--body', 'Body', '--button1', 'Yes', '--button2', 'No' ], argv
    assert_empty stdin
  end

  def test_alert_rejects_unknown_style
    error = assert_raises(RuntimeError) { TextMate::UI.alert(:bogus, 'T', 'B') }
    assert_match(/:warning/, error.message)
  end

  def test_menu
    reply(PLIST_HEADER + "<dict>\n\t<key>_index</key>\n\t<integer>2</integer>\n\t<key>title</key>\n\t<string>c</string>\n</dict>\n</plist>\n")
    assert_equal 2, TextMate::UI.menu([ 'a', nil, 'c' ])
    assert_equal [ 'menu', '--items' ], argv.first(2)
  end

  def test_menu_cancel
    reply(CANCELLED)
    assert_nil TextMate::UI.menu([ 'a' ])
  end

  def test_missing_dialog
    ENV.delete('DIALOG')
    assert_raises(RuntimeError) { TextMate::UI.request_file }
  end

  def test_pretty_print_exception
    raise ArgumentError, 'bad'
  rescue ArgumentError => e
    str = TextMate::UI.pretty_print_exception(e)
    assert_match(/\AArgumentError: bad\n\n/, str)
    assert_match(/At line \d+ in ‘test_ui\.rb’ \(inside method ‘TestUI#test_pretty_print_exception’\)/, str)
  end
end
