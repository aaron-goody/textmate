# Documentation lookup for the Objective-C bundle’s “Documentation for
# Word / Selection” and “Documentation for Selector” commands.
#
# Apple’s documentation is found in the navigator indexes behind
# developer.apple.com/documentation (https://developer.apple.com/tutorials/data/index/«framework»,
# DocC’s RenderIndex format), which list every symbol of a framework with its
# Objective-C name and documentation path. Indexes are cached for a week in
# ~/Library/Caches/com.macromates.TextMate/AppleDocumentation. Symbols that
# are not found open developer.apple.com’s search. Man pages and the C++
# standard library (cppreference.com) are looked up as well.
#
# TM_APPLE_DOCUMENTATION_URL overrides https://developer.apple.com.
require "#{ENV['TM_SUPPORT_PATH']}/lib/exit_codes"
require "#{ENV['TM_SUPPORT_PATH']}/lib/escape"
require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"
require 'cgi/escape'
require 'fileutils'
require 'json'
require 'net/http'
require 'uri'
require 'zlib'

module AppleDocumentation
  BASE_URL   = (ENV['TM_APPLE_DOCUMENTATION_URL'] || 'https://developer.apple.com').chomp('/')
  CACHE_DIR  = File.expand_path('~/Library/Caches/com.macromates.TextMate/AppleDocumentation')
  CACHE_TIME = 7 * 24 * 60 * 60
  USER_AGENT = 'TextMate-Objective-C/2.0 (https://macromates.com/)'

  DEFAULT_FRAMEWORKS = %w[ Foundation AppKit ]
  PREFIX_FRAMEWORKS  = { 'CF' => 'CoreFoundation', 'CG' => 'CoreGraphics', 'CA' => 'QuartzCore', 'CI' => 'CoreImage',
                         'CT' => 'CoreText', 'WK' => 'WebKit', 'MTL' => 'Metal', 'dispatch_' => 'Dispatch', 'objc_' => 'ObjectiveC' }

  Entry = Struct.new(:title, :parent, :type, :path) do
    def name
      title.sub(/\A[-+] /, '')
    end

    def url
      BASE_URL + path
    end

    def menu_title
      parent.nil? || !%w[ method property ].include?(type) ? title : "#{parent} #{title}"
    end
  end

  module_function

  def search_url (query)
    "#{BASE_URL}/search/?q=#{CGI.escape(query)}"
  end

  # Frameworks whose documentation probably has +query+, guessed from the
  # bundle’s Cocoa symbol lists, else the default frameworks.
  def frameworks_for (query)
    support = ENV['TM_BUNDLE_SUPPORT']
    class_frameworks = Hash[read_list("#{support}/CocoaClassesWithFramework.txt.gz").map { |line| line.split("\t").first(2) }]

    res = [ class_frameworks[query] ]
    if query =~ /\A\w+:?(\w+:)*\z/ # a selector or method name
      read_list("#{support}/CocoaMethods.txt.gz").each do |line|
        name, _, _, klass = line.split("\t")
        res << class_frameworks[klass] if name == query
      end
    end
    PREFIX_FRAMEWORKS.each { |prefix, framework| res << framework if query.start_with?(prefix) }
    res = res.compact.uniq
    res.empty? ? DEFAULT_FRAMEWORKS : res
  end

  def read_list (path)
    File.exist?(path) ? Zlib::GzipReader.open(path) { |gz| gz.read.force_encoding('UTF-8').split("\n") } : []
  end

  # Symbols documented in +framework+, from the cache or developer.apple.com.
  def symbols (framework)
    cache = File.join(CACHE_DIR, "#{framework.downcase}.tsv")
    fresh = File.exist?(cache) && Time.now - File.mtime(cache) < CACHE_TIME
    unless fresh
      if index = download_index(framework)
        FileUtils.mkdir_p(CACHE_DIR)
        File.write("#{cache}.tmp", index.map { |e| e.to_a.join("\t") }.join("\n"))
        File.rename("#{cache}.tmp", cache)
        return index
      end
    end
    return [] unless File.exist?(cache) # offline and never cached
    File.read(cache, encoding: 'UTF-8').split("\n").map { |line| Entry.new(*line.split("\t", -1).map { |e| e.empty? ? nil : e }) }
  end

  # Objective-C symbols in the navigator index of +framework+, or nil.
  def download_index (framework)
    uri = URI("#{BASE_URL}/tutorials/data/index/#{framework.downcase}")
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 10, read_timeout: 30) do |http|
      http.request(Net::HTTP::Get.new(uri, 'User-Agent' => USER_AGENT))
    end
    return [] if res.is_a?(Net::HTTPNotFound) # not a framework with documentation
    return nil unless res.is_a?(Net::HTTPSuccess)

    # Members can be grouped under topic pages (NSView’s addSubview: is in
    # “View Hierarchy”), so their parent is found by path: …/nsview/addsubview(_:).
    index, titles = [], {}
    walk = lambda do |nodes|
      nodes.to_a.each do |node|
        next unless node.is_a?(Hash)
        title, path = node['title'].to_s, node['path']
        if path && !title.empty? && !title.include?("\t") && node['type'] != 'groupMarker'
          index << Entry.new(title, nil, node['type'], path)
          titles[path] ||= title
        end
        walk.call(node['children'])
      end
    end
    walk.call(JSON.parse(res.body).dig('interfaceLanguages', 'occ'))
    index.each { |entry| entry.parent = titles[File.dirname(entry.path)] }
  rescue SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, JSON::ParserError
    nil
  end

  # Documented symbols named +query+ (“NSView”, “initWithFrame:”, …).
  def lookup (query, types: nil)
    frameworks_for(query).flat_map { |framework| symbols(framework) }.select do |entry|
      entry.name == query && (types.nil? || types.include?(entry.type))
    end.uniq(&:path)
  end
end

Reference = Struct.new(:title, :url)

def apple_references (query, types: nil)
  AppleDocumentation.lookup(query, types: types).map { |entry| Reference.new(entry.menu_title, entry.url) }
end

def man_page (query)
  return [] unless query =~ /\A\w+\z/
  pages = %x{ man 2>/dev/null -S2:3 -w #{e_sh query} }
  pages.split("\n").map { |e| $1 if e =~ %r{/#{query}\.(.*?)(\.gz)?$} }.compact.sort.uniq.map do |sect|
    page = %x{ #{e_sh ENV['TM_SUPPORT_PATH']}/bin/html_man.sh #{e_sh sect} #{e_sh query} }
    Reference.new("#{query}(#{sect})", page)
  end
end

def cxx_lookup (query)
  File.open("#{ENV['TM_BUNDLE_SUPPORT']}/CppReferenceWiki.tsf").grep(/^#{Regexp.escape query}\t([^\t\n]+)$/) do
    Reference.new($1, "https://en.cppreference.com/index.php?search=#{CGI.escape($1)}")
  end
end

def show_document (results, query)
  if results.empty?
    url = AppleDocumentation.search_url(query)
  elsif results.size == 1
    url = results.first.url
  else
    items = results.sort_by(&:title).map { |ref| { 'title' => ref.title, 'url' => ref.url } }
    choice = TextMate::UI.menu(items) or TextMate.exit_discard
    url = choice['url']
  end

  url = "file://#{url}" if url.start_with?('/')
  TextMate.exit_show_html "<meta http-equiv='Refresh' content='0;URL=#{CGI.escapeHTML(url)}'>"
end

def documentation_for_word
  query = ENV['TM_SELECTED_TEXT'] || ENV['TM_CURRENT_WORD']
  query = $& if query.to_s =~ /\w*/

  if query.to_s.empty?
    query = %x{ /usr/bin/pbpaste -pboard find }
    query = $& if query =~ /\w+/
    query = TextMate::UI.request_string :title => "Documentation Search", :default => query, :prompt => "Search documentation for word"
    TextMate.exit_discard if query.nil? || query.strip.empty?
    query = query.strip
  end

  show_document(apple_references(query) + man_page(query) + cxx_lookup(query), query)
end

def documentation_for_selector
  lines = STDIN.readlines

  # selector = doc[(start_char + 1)...end_char]
  selector = lines.join(" ")[1..-2].to_s

  # Whittle out everything but the selectors.
  selector.gsub!(/\n/m, ' ')                  # remove newlines
  selector.gsub!(/".*"\]/, ' ')               # remove any string constants (may hold :)
  selector.gsub!(/@selector\([^\)]+\)/, '')   # remove @selector()s
  selector.gsub!(/\[.*?\]/, ' ')              # remove nested messages
  query = selector.scan(/\w+:/).join

  if query == ''
    # Must have a message with no : in it, i.e. [fred init]
    query = selector[/\w+\s*$/].to_s.strip
  end
  TextMate.exit_show_tool_tip 'No selector found.' if query.empty?

  show_document(apple_references(query, types: %w[ method property ]), query)
end
