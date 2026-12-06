require_relative 'helper'
require 'json'

# For every shipped bundle: all Python (files under Support/ and Templates/
# by extension or #!, inline command scripts with a python #! and
# <<'PYTHON' here-documents in commands) must compile with python3, must not
# import Python 2-only modules, and nothing may run `python` (Python 2, gone
# from macOS) or `pythonw`.
#
# Bundle code written in Python requires python3, i.e. the Command Line
# Tools (TextMate does not embed Python); prefer tmruby for new helpers.
class TestBundlePythonSources < Minitest::Test
  PYTHON_SHEBANG = %r{\A#!\s*(?:/usr/bin/env\s+)?(?:\S*/)?python[\d.]*w?\b}
  HEREDOC        = /<<-?\s*(['"]?)(PYTHON|PY)\1[^\n]*\n(.*?)^\s*\2\s*$/m
  PY_DIRS        = %w[ Support Templates ]

  # Code that only ran on Python 2.
  PY2_ONLY = {
    /^\s*(?:import|from)\s+(?:urllib2|urlparse|cPickle|cStringIO|StringIO|new|sgmllib|htmlentitydefs|HTMLParser|commands|imp|httplib|Queue|ConfigParser|__builtin__)\b/ => 'Python 2 module',
    /^\s*from\s+cgi\s+import\s+escape\b/  => 'cgi.escape (removed in 3.8; use html.escape)',
    /^\s*from\s+types\s+import\s+NoneType\b/ => 'types.NoneType (Python 2 / 3.10+ only)',
    /\b(?:basestring|unicode|xrange|raw_input|execfile)\s*\(/ => 'Python 2 builtin',
    /\.has_key\(|\.iteritems\(\)|\.itervalues\(\)|\.iterkeys\(\)/ => 'Python 2 dict method',
  }

  # Ways of running Python 2.
  LEGACY_PYTHON = {
    %r{\A#!\s*(?:/usr/bin/env\s+)?(?:\S*/)?python(?:2[\d.]*)?w?(?:\s|\z)} => '#! python (use python3)',
    %r{/usr/bin/env\s+python(?:2[\d.]*)?w?(?:\s|$)}                   => '/usr/bin/env python (use python3)',
    /TM_PYTHON:?[-=]python(?:2[\d.]*)?w?\b(?![\d.])/                  => '${TM_PYTHON:-python} (use python3)',
    /(["'])python(?:2[\d.]*)?w?\1/                                     => '"python" (use "python3")',
    /(?:^|[|;&]\s*|\$\(\s*|\bexec\s+)python(?:2[\d.]*)?w?\s/           => 'runs python (use python3)',
  }

  Source = Struct.new(:label, :code, :template)

  def self.items (bundle)
    BundlesTest::ITEM_DIRS.flat_map do |dir|
      Dir.glob(File.join(bundle, dir, '*.{plist,tmCommand,tmDragCommand}')).sort.filter_map do |path|
        item = OSX::PropertyList.load(File.binread(path)) rescue next
        [ "#{path.delete_prefix(bundle + '/')} (#{item['name']})", item['command'].to_s ]
      end
    end
  end

  def self.python_sources (bundle)
    res = []
    PY_DIRS.each do |dir|
      Dir.glob(File.join(bundle, dir, '**', '*')).sort.each do |path|
        next if File.directory?(path) || File.symlink?(path)
        first_line = File.binread(path, 256).to_s.lines.first.to_s.force_encoding('UTF-8').scrub
        next unless path.end_with?('.py') || first_line.match?(PYTHON_SHEBANG)
        res << Source.new(path.delete_prefix(bundle + '/'), File.binread(path), dir == 'Templates')
      end
    end
    items(bundle).each do |label, code|
      res << Source.new(label, code, false) if code.match?(PYTHON_SHEBANG)
      code.scan(HEREDOC) { res << Source.new("#{label} <<#{$2}", $3, false) }
    end
    res
  end

  def python3
    return @@python3 if defined?(@@python3)
    path = %x{command -v python3 2>/dev/null}.chomp
    ok = !path.empty? && system(path, '-c', 'import sys; sys.exit(sys.version_info < (3, 9))', out: File::NULL, err: File::NULL)
    @@python3 = ok ? path : nil
  end

  COMPILE = <<~'PY'
    import json, sys, warnings
    problems = []
    for label, code in json.load(sys.stdin):
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            try:
                compile(code.encode("utf-8", "surrogateescape"), label, "exec", dont_inherit=True)
            except (SyntaxError, ValueError) as e:
                problems.append("%s:%s: %s" % (label, getattr(e, "lineno", "?"), e))
        problems += ["%s:%s: %s" % (label, w.lineno, w.message) for w in caught]
    print(json.dumps(problems))
  PY

  def compile_all (sources)
    payload = sources.map do |src|
      code = src.code.dup.force_encoding('UTF-8').scrub
      # template placeholders such as ${TM_NEW_FILE_BASENAME}
      code = code.gsub(/\$\{[^}]+\}/, 'Placeholder') if src.template
      [ src.label, code ]
    end
    out, err, status = Open3.capture3(python3, '-I', '-c', COMPILE, stdin_data: JSON.generate(payload))
    assert status.success?, err
    JSON.parse(out)
  end

  BundlesTest::BUNDLES.each do |bundle|
    sources = python_sources(bundle)
    items   = items(bundle)
    id = BundlesTest.name(bundle).gsub(/\W+/, '_')

    unless sources.empty?
      define_method("test_#{id}_python_compiles") do
        skip 'python3 (3.9+) not available' unless python3
        problems = compile_all(sources)
        assert_empty problems, problems.join("\n")
      end

      define_method("test_#{id}_no_python2_code") do
        hits = sources.flat_map do |src|
          src.code.dup.force_encoding('UTF-8').scrub.each_line.with_index(1).flat_map do |line, lineno|
            PY2_ONLY.filter_map { |re, what| "#{src.label}:#{lineno}: #{what}" if line.match?(re) }
          end
        end
        assert_empty hits, hits.join("\n")
      end
    end

    scripts = items + sources.reject { |src| src.label.include?('<<') }.map { |src| [ src.label, src.code ] }
    define_method("test_#{id}_no_python2_interpreter") do
      hits = scripts.flat_map do |label, code|
        code.dup.force_encoding('UTF-8').scrub.each_line.with_index(1).flat_map do |line, lineno|
          LEGACY_PYTHON.filter_map do |re, what|
            next if re.source.start_with?('\A#!') && lineno > 1
            "#{label}:#{lineno}: #{what}" if line.match?(re)
          end
        end
      end
      assert_empty hits, hits.join("\n")
    end
  end
end
