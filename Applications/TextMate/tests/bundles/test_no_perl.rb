require_relative 'helper'

# The bundles shipped in the app must not need Perl: macOS’s system Perl is
# deprecated. Markdown is rendered by cmark-gfm (Bundle Support’s
# markdown_to_html), scripts use tmruby, one-liners sed/tr/bash.
#
# Checked: no Perl files, no perl shebangs (scripts, and every string in a
# property list, i.e. commands, drag commands, snippets, templates, macros),
# and no perl command in shell code. Grammars are skipped (they describe
# Perl, not run it), and so are prose documents.
class TestNoPerl < Minitest::Test
  PERL_FILE    = /\.(?:pl|pm|cgi)\z/
  PERL_SHEBANG = %r{\A#!\s*(?:/usr/bin/env\s+)?(?:\S*/)?perl\d*\b}
  # perl, or a Perl script (Markdown.pl), as a command word: at the start of a
  # line or after a shell separator, pipe, $( or `, maybe after VAR=value.
  PERL_COMMAND = %r{(?:^|[|;&(`\{]|\$\(|\b(?:then|do|else|exec|xargs|env)\b)\s*(?:[A-Z_]+=\S*\s+)*(?:perl\d*|["']?[^\s"'|;&<>]*\.pl["']?)(?=\s|$|['"|;&<>])}
  PROSE        = /\.(?:md|mdown|markdown|txt|html|rdoc|css|js|json|svg|png|gif|jpg|tiff|icns|pdf|nib)\z/i
  # Third-party code that is copied in unmodified and never runs perl (it only mentions it).
  VENDORED     = %r{/vendor/|/Support/resource/prototype\.js\z}

  def each_file (&block)
    BundlesTest::BUNDLES.each do |bundle|
      Dir.glob(File.join(bundle, '**', '*'), File::FNM_DOTMATCH).sort.each do |path|
        next if File.directory?(path) || File.symlink?(path)
        rel = path.delete_prefix(BundlesTest::DIR + '/')
        next if rel.include?('/Syntaxes/') || rel.match?(VENDORED)
        yield path, rel
      end
    end
  end

  # Every piece of code in a file: the file itself, or each string in a property list.
  def each_script (path, rel)
    data = File.binread(path)
    if path.match?(/\.(?:plist|tm[A-Za-z]+)\z/) && (item = (OSX::PropertyList.load(data) rescue nil))
      BundlesTest.each_string(item) { |str, keys| yield str, "#{rel} #{keys.join('.')}" }
    else
      yield data.force_encoding('UTF-8').scrub, rel
    end
  end

  def test_no_perl_files
    perl_files = []
    each_file { |path, rel| perl_files << rel if rel.match?(PERL_FILE) }
    assert_empty perl_files
  end

  def test_no_perl_shebangs_or_commands
    offenders = []
    each_file do |path, rel|
      next if rel.match?(PROSE)
      each_script(path, rel) do |code, label|
        offenders << "#{label}: shebang" if code.match?(PERL_SHEBANG)
        heredoc = nil # the body of a shell here-document is data (e.g. Markdown for a Help page)
        code.each_line.with_index(1) do |line, n|
          if heredoc
            heredoc = nil if line.strip == heredoc
            next
          end
          heredoc = $2 if line =~ /<<[-~]?\s*(['"]?)([A-Z_][A-Z0-9_]*)\1/ && !line.include?('<<<')
          next if line.lstrip.start_with?('#') # shell/Ruby comment
          offenders << "#{label}:#{n}: #{line.strip}" if line.match?(PERL_COMMAND)
        end
      end
    end
    assert_empty offenders
  end

  # The patterns above catch what the shipped bundles used to do.
  def test_patterns
    [ "perl -pe 's/a/b/'", "x | perl -pe 's/a/b/'", "x|perl -e1", "CH=$(perl <<<$X -pe 's/a/b/')",
      "`echo $X | perl -pe 's/a/b/'`", "  perl \"$TM_BUNDLE_SUPPORT/Diff.pl\"", "if true; then perl -e1; fi", "LC_ALL=C perl -pe 1",
      "Markdown.pl <<'EOF'|SmartyPants.pl", "x|\"$TM_SUPPORT_PATH/bin/SmartyPants.pl\"" ].each do |code|
      assert_match PERL_COMMAND, code
    end
    [ "source.perl", "perl.tmbundle", "a peril", "superl x", "properly", "Perl scripts are recognized", %q{<!-- #tminclude "scripts/header.pl" -->}, %q{the "header.pl" script} ].each do |code|
      refute_match PERL_COMMAND, code
    end
    assert_match PERL_SHEBANG, "#!/usr/bin/perl -w\n"
    assert_match PERL_SHEBANG, "#!/usr/bin/env perl\n"
    refute_match PERL_SHEBANG, "#!/usr/bin/env tmruby\n"
  end
end
