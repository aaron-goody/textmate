require_relative 'helper'
require 'tempfile'

# The Help commands that render Markdown (with Bundle Support’s
# markdown_to_html / markdown_to_help.rb, i.e. cmark-gfm), run like TextMate
# runs commands: each must produce a complete HTML page without errors.
class TestHelpCommands < Minitest::Test
  THEMES = File.join(BundlesTest::DIR, 'Themes.tmbundle', 'Support', 'web-themes')

  # command → [ text the page must contain, … ]
  COMMANDS = {
    'Apache.tmbundle/Commands/Help.tmCommand'                       => [ %Q{<a href="help:anchor=&#x27;environment_variables&#x27;%20bookID=&#x27;TextMate%20Help&#x27;">TextMate help</a>} ],
    'HTML.tmbundle/Commands/About Persistent Includes.tmCommand'    => [ '<h2>Including Files</h2>', 'The “Add Persistent Include” command' ],
    'Markdown.tmbundle/Commands/Syntax Cheat Sheet.tmCommand'       => [ '<h2>Tables</h2>' ],
    'Objective-C.tmbundle/Commands/Help.tmCommand'                  => [ "Table of Contents" ],
    'PHP.tmbundle/Commands/Help.tmCommand'                          => [ "Table of Contents" ],
    'PHP.tmbundle/Commands/PHPDoc Help.tmCommand'                   => [ '<li><code>doc_c</code> — Class</li>' ],
    'Python.tmbundle/Commands/Help.tmCommand'                       => [ '<h2>Which Python is used</h2>' ],
    'Ruby.tmbundle/Commands/Help.tmCommand'                         => [ "</ol>\n<p>“Reformat Document” prefers" ],
    'SQL.tmbundle/Commands/Help.tmCommand'                          => [ "Table of Contents" ],
    'Subversion.tmbundle/Commands/Help.plist'                       => [ "Table of Contents", '<h2><a id=\'sect_2.3\'' ],
    'TODO.tmbundle/Commands/Help.tmCommand'                         => [ "Table of Contents" ],
  }

  def run_help (rel)
    code = OSX::PropertyList.load(File.binread(File.join(BundlesTest::DIR, rel)))['command']
    code = %Q{#!/bin/bash\n[[ -f "${TM_SUPPORT_PATH}/lib/bash_init.sh" ]] && . "${TM_SUPPORT_PATH}/lib/bash_init.sh"\n\n} + code unless code.start_with?('#!')
    env = {
      'TM_SUPPORT_PATH'   => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT' => File.join(BundlesTest::DIR, rel.split('/').first, 'Support'),
      'TM_BUNDLED_RUBY'   => RbConfig.ruby,
      'TM_THEME_PATH'     => THEMES,
      'PATH'              => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}",
      'LANG'              => 'en_US.UTF-8',
    }
    Tempfile.create('tm_command') do |f|
      f.write(code)
      f.close
      File.chmod(0700, f.path)
      Open3.capture3(env, [ f.path, f.path ], stdin_data: '')
    end
  end

  COMMANDS.each do |rel, expected|
    define_method("test_#{rel.sub('.tmbundle', '').gsub(/\W+/, '_')}") do
      BundleSupportTest.skip_unless_cmark(self)
      out, err, status = run_help(rel)
      assert status.success?, err
      assert_empty err
      out.force_encoding('UTF-8')
      assert out.valid_encoding?
      expected.each { |text| assert_includes out, text }
    end
  end
end
