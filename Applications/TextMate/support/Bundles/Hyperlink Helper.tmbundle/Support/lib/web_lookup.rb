# Find links for the Hyperlink Helper’s lookup commands using keyless web
# services: Wikipedia’s OpenSearch API and DuckDuckGo’s “\” (first result)
# redirect. The base URLs can be overridden with TM_WIKIPEDIA_API_URL (e.g.
# another language’s https://de.wikipedia.org/w/api.php) and TM_DUCKDUCKGO_URL.
require 'cgi/escape'
require 'json'
require 'net/http'
require 'uri'

module WebLookup
  USER_AGENT    = 'TextMate-HyperlinkHelper/2.0 (https://macromates.com/)'
  WIKIPEDIA_API = ENV['TM_WIKIPEDIA_API_URL'] || 'https://en.wikipedia.org/w/api.php'
  DUCKDUCKGO    = ENV['TM_DUCKDUCKGO_URL'] || 'https://duckduckgo.com/'

  class Error < StandardError; end

  Link = Struct.new(:url, :title)

  module_function

  # GET +url+, following up to +redirects+ redirects; returns the last response.
  def get (url, redirects: 0)
    uri = URI(url)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 10, read_timeout: 15) do |http|
      http.request(Net::HTTP::Get.new(uri, 'User-Agent' => USER_AGENT, 'Accept-Language' => 'en'))
    end
    if redirects > 0 && res.is_a?(Net::HTTPRedirection) && res['location']
      return get(URI.join(url, res['location']).to_s, redirects: redirects - 1)
    end
    res
  rescue SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError => e
    raise Error, "Could not connect to #{uri.host}: #{e.message}"
  end

  # Wikipedia articles matching +phrase+, best match first, as [Link].
  # https://www.mediawiki.org/wiki/API:Opensearch
  def wikipedia (phrase, limit: 10)
    uri = URI(WIKIPEDIA_API)
    uri.query = URI.encode_www_form(action: 'opensearch', format: 'json', formatversion: 2, namespace: 0,
                                    redirects: 'resolve', limit: limit, search: phrase.strip)
    res = get(uri.to_s)
    raise Error, "Wikipedia responded with “#{res.code} #{res.message}”." unless res.is_a?(Net::HTTPSuccess)
    _, titles, _, urls = JSON.parse(res.body)
    titles.zip(urls).map { |title, url| Link.new(url, title) }
  rescue JSON::ParserError, TypeError, NoMethodError
    raise Error, 'Unexpected response from Wikipedia.'
  end

  # URL of DuckDuckGo’s first result for +phrase+ (its “\” prefix), or nil.
  # DuckDuckGo answers with a redirect, either as a 3xx Location or as a
  # meta refresh to its /l/?uddg=«url» link wrapper.
  def first_result (phrase)
    uri = URI(DUCKDUCKGO)
    uri.query = URI.encode_www_form(q: "\\#{phrase.strip}")
    res = get(uri.to_s)
    location = res['location'] if res.is_a?(Net::HTTPRedirection)
    location ||= $1 if res.is_a?(Net::HTTPSuccess) && res.body.to_s =~ /<meta[^>]+http-equiv=['"]?refresh['"]?[^>]+content=['"]\d+;\s*url=([^'"]+)/i
    return nil if location.nil?

    url = URI.join(uri.to_s, CGI.unescapeHTML(location))
    if url.host == uri.host
      target = URI.decode_www_form(url.query.to_s).assoc('uddg')
      return nil if target.nil? # e.g. no results: a search page
      url = URI(target.last)
    end
    url.to_s if url.is_a?(URI::HTTP)
  rescue URI::Error
    nil
  end

  # Contents of the <title> of the page at +url+, or nil.
  def page_title (url)
    res = get(url, redirects: 5)
    return nil unless res.is_a?(Net::HTTPSuccess) && res.body.to_s.b =~ %r{<title[^>]*>([^<]*)</title>}i
    title = CGI.unescapeHTML($1.force_encoding('UTF-8').scrub).gsub(/\s+/, ' ').strip
    title unless title.empty?
  rescue Error
    nil
  end
end
