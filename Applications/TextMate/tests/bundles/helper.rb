# Shared code for tests that cover every bundle shipped in the app
# (Applications/TextMate/support/Bundles).
require_relative '../bundle_support/helper'
require BundleSupportTest.lib('osx/plist')

module BundlesTest
  DIR     = File.expand_path('../../support/Bundles', __dir__)
  BUNDLES = Dir.glob(File.join(DIR, '*.tmbundle')).sort

  ITEM_DIRS      = %w[ Commands DragCommands ]
  RUBY_SHEBANG   = %r{\A#!\s*(?:/usr/bin/env\s+)?(?:\S*/)?(ruby(?:18|20)?|tmruby|macruby)\b}
  LEGACY_SHEBANG = %r{\A#!\s*(?:/usr/bin/env\s+)?(?:\S*/)?ruby(?:18|20)\b}

  # Bundles vendored from upstream that have not been ported to Ruby 4 yet:
  # their checks are skipped. Remove a bundle once it passes.
  PENDING = []

  Source = Struct.new(:bundle, :label, :code, :shebang)

  module_function

  def name (bundle)
    File.basename(bundle, '.tmbundle')
  end

  # Every piece of Ruby in a bundle: scripts under Support/ (by extension or
  # shebang) and the inline scripts of commands and drag commands.
  def ruby_sources (bundle)
    res = []

    Dir.glob(File.join(bundle, 'Support', '**', '*')).sort.each do |path|
      next if File.directory?(path) || File.symlink?(path) || path.include?('/vendor/')
      head = File.binread(path, 256).to_s
      first_line = head.lines.first.to_s.force_encoding('UTF-8').scrub
      next unless path.end_with?('.rb') || first_line.match?(RUBY_SHEBANG)
      code = File.binread(path).force_encoding('UTF-8')
      res << Source.new(bundle, path.delete_prefix(bundle + '/'), code, first_line[RUBY_SHEBANG] ? first_line.chomp : nil)
    end

    # Every property list outside Support (commands, drag commands, macros, templates, preferences, …):
    # any string value that starts with a Ruby shebang is a script.
    Dir.glob(File.join(bundle, '**', '*')).sort.each do |path|
      next if File.directory?(path) || path.start_with?(File.join(bundle, 'Support') + '/')
      next unless path.match?(/\.(?:plist|tm[A-Za-z]+)\z/)
      item = OSX::PropertyList.load(File.binread(path)) rescue next
      each_string(item) do |code, keys|
        first_line = code.lines.first.to_s
        next unless first_line.match?(RUBY_SHEBANG)
        name = item.is_a?(Hash) && item['name'] ? " (#{item['name']})" : ''
        res << Source.new(bundle, "#{path.delete_prefix(bundle + '/')}#{name} #{keys.join('.')}".rstrip, code, first_line.chomp)
      end
    end

    res
  end

  # Yield every string in a property list with the keys/indexes leading to it.
  def each_string (obj, keys = [], &block)
    case obj
    when String then yield obj, keys
    when Hash   then obj.each { |key, value| each_string(value, keys + [ key ], &block) }
    when Array  then obj.each_with_index { |value, i| each_string(value, keys + [ i ], &block) }
    end
  end

  # Compile code with the running Ruby; returns [ok, messages].
  def compile (code, label)
    old_stderr, $stderr = $stderr, StringIO.new
    old_verbose, $VERBOSE = $VERBOSE, true
    RubyVM::InstructionSequence.compile(code, label)
    [ true, $stderr.string ]
  rescue SyntaxError => e
    [ false, e.message ]
  ensure
    $stderr, $VERBOSE = old_stderr, old_verbose
  end
end
