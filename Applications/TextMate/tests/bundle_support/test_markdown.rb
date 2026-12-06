require_relative 'helper'
require 'tmpdir'

# Markdown → HTML in Bundle Support: bin/markdown_to_html (cmark-gfm),
# lib/tm/markdown.rb (Markdown Preview, honors TM_MARKDOWN), lib/markdown_to_help.rb
# (the bundles’ Help commands).
class TestMarkdown < Minitest::Test
  BIN = File.join(BundleSupportTest::SUPPORT, 'bin')

  def markdown_to_html (input, *args, env: {})
    path = File.join(BIN, 'markdown_to_html')
    out, err, status = Open3.capture3(env, [ path, path ], *args, stdin_data: input)
    assert status.success?, err
    assert_empty err
    out
  end

  def test_commonmark_and_github_extensions
    BundleSupportTest.skip_unless_cmark(self)
    html = markdown_to_html(<<~MD)
      # Title

      ```ruby
      puts 1 < 2
      ```

      | a | b |
      |---|--:|
      | 1 | ~~2~~ |

      - [x] done
      - [ ] todo

      See https://macromates.com and "quotes" -- here.

      <div class="note">raw *HTML* passes through</div>

      Footnote[^1].

      [^1]: The note.
    MD
    assert_includes html, '<h1>Title</h1>'
    assert_includes html, %Q{<pre><code class="language-ruby">puts 1 &lt; 2\n</code></pre>}
    assert_includes html, '<th align="right">b</th>'
    assert_includes html, '<td align="right"><del>2</del></td>'
    assert_includes html, '<li><input type="checkbox" checked="" disabled="" /> done</li>'
    assert_includes html, '<a href="https://macromates.com">https://macromates.com</a>'
    assert_includes html, '<div class="note">raw *HTML* passes through</div>'
    assert_includes html, '&quot;quotes&quot; -- here', 'no smart punctuation unless asked for'
    assert_includes html, 'class="footnotes"'
  end

  def test_smart_punctuation
    BundleSupportTest.skip_unless_cmark(self)
    assert_equal "<p>“It’s” – here — and… ‘there’</p>\n", markdown_to_html(%Q{"It's" -- here --- and... 'there'\n}, '--smart')
  end

  def test_utf8
    BundleSupportTest.skip_unless_cmark(self)
    assert_equal "<p>grüße <em>日本</em></p>\n", markdown_to_html("grüße *日本*\n")
  end

  def test_missing_cmark
    path = File.join(BIN, 'markdown_to_html')
    _out, err, status = Open3.capture3({ 'TM_CMARK' => '/nonexistent/cmark-gfm' }, [ path, path ], stdin_data: "x\n")
    refute status.success?
    refute_empty err
  end

  # ===========================
  # = TextMate::Markdown.to_html =
  # ===========================

  def to_html (input, env, options = '{}')
    clear = { 'TM_MARKDOWN' => nil, 'TM_MARKDOWN_PRE_FILTER' => nil, 'TM_MARKDOWN_POST_FILTER' => nil }
    out, err, status = Open3.capture3(ENV.to_h.merge(clear).merge(env).compact, RbConfig.ruby, '-w', '-r', BundleSupportTest.lib('tm/markdown'), '-e', "print TextMate::Markdown.to_html($stdin.read, #{options})", stdin_data: input)
    assert status.success?, err
    assert_empty err
    out
  end

  def test_to_html_default
    BundleSupportTest.skip_unless_cmark(self)
    assert_equal "<p>Standard markdown processor</p>\n", to_html('Standard markdown processor', {})
    assert_includes to_html("| a |\n|---|\n| b |\n", {}), '<td>b</td>'
    assert_equal %Q{<p data-sourcepos="1:1-1:10">“a” – <em>b</em></p>\n}, to_html(%Q{"a" -- *b*\n}, {}, ':smart => true, :sourcepos => true')
  end

  def test_to_html_custom_processor
    assert_equal 'rossecorp nwodkram motsuC', to_html('Custom markdown processor', 'TM_MARKDOWN' => 'rev').chomp
    assert_equal '"a"', to_html('"a"', { 'TM_MARKDOWN' => 'cat' }, ':smart => true, :sourcepos => true'), 'options only apply to cmark-gfm'
  end

  def test_to_html_filters
    BundleSupportTest.skip_unless_cmark(self)
    assert_equal "<p>sretlif   erp   elpitlum</p>\n", to_html('multiple pre filters', 'TM_MARKDOWN_PRE_FILTER' => "sed -e 's/ /   /g':rev")
    assert_equal "<*>deretlif tso* dna er*</*>\n", to_html('pre and post filtered', 'TM_MARKDOWN_PRE_FILTER' => 'rev', 'TM_MARKDOWN_POST_FILTER' => "tr p '*'")
  end

  # ======================
  # = markdown_to_help.rb =
  # ======================

  def test_help_without_cmark
    _out, err, status = Open3.capture3({ 'TM_CMARK' => '/nonexistent/cmark-gfm' }, RbConfig.ruby, BundleSupportTest.lib('markdown_to_help.rb'), stdin_data: "# x\n")
    refute status.success?
    assert_match(/markdown_to_html failed/, err)
  end

  def help (markdown)
    out, err, status = Open3.capture3({ 'TM_BUNDLE_SUPPORT' => '/Bundle/Support' }, RbConfig.ruby, '-w', BundleSupportTest.lib('markdown_to_help.rb'), stdin_data: markdown)
    assert status.success?, err
    assert_empty err
    out
  end

  def test_help
    BundleSupportTest.skip_unless_cmark(self)
    html = help(<<~MD)
      # Intro

      See [Bundles](?bundles) and the [next section](#sect_1.1) -- "quoted".

      ## Second `part`

      Text.

      # Third
    MD
    assert_includes html, '<base href="file:///Bundle/Support/" />'
    # table of contents
    assert_includes html, %Q{<li>1 <a href='javascript:goTo(&quot;sect_1&quot;)'>Intro</a>}
    assert_includes html, %Q{<li>1.1 <a href='javascript:goTo(&quot;sect_1.1&quot;)'>Second <code>part</code></a></li>}
    assert_includes html, %Q{<li>2 <a href='javascript:goTo(&quot;sect_2&quot;)'>Third</a></li>}
    # numbered headings that link back to the table of contents
    assert_includes html, %Q{<hr />\n<h1><a id='sect_1' href='javascript:goTo(&quot;sect_0&quot;)' style='text-decoration:none' class='uplink'>1 Intro</a></h1>\n}
    assert_includes html, %Q{<h2><a id='sect_1.1' href='javascript:goTo(&quot;sect_0&quot;)' style='text-decoration:none' class='uplink'>1.1 Second <code>part</code></a></h2>\n}
    # [text](?anchor) opens TextMate’s help book; local anchors scroll; smart punctuation
    assert_includes html, %Q{<p>See <a href="help:anchor=&#x27;bundles&#x27;%20bookID=&#x27;TextMate%20Help&#x27;">Bundles</a> and the <a href='javascript:goTo(&quot;sect_1.1&quot;)'>next section</a> – “quoted”.</p>}
  end
end
