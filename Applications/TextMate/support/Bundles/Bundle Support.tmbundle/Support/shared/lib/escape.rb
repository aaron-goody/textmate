require "#{ENV['TM_SUPPORT_PATH']}/private/track_usage.rb"

# escape text to make it useable in a shell script as one “word” (string)
# Works on bytes so non-ASCII (bytes 0x7F–0xFF, even invalid UTF-8) is left alone.
def e_sh(str)
	str = str.to_s
	str.b.gsub(/(?=[^a-zA-Z0-9_.\/\-\x7F-\xFF\n])/n, '\\').gsub(/\n/, "'\n'").sub(/^$/, "''").force_encoding(str.encoding)
end

# escape text for use in a TextMate snippet
def e_sn(str)
	str.to_s.gsub(/(?=[$`\\])/, '\\')
end

# escape text for use in a TextMate snippet placeholder
def e_snp(str)
	str.to_s.gsub(/(?=[$`\\}])/, '\\')
end

# escape text for use in an AppleScript string
def e_as(str)
	str.to_s.gsub(/(?=["\\])/, '\\')
end

# URL escape a string but preserve slashes (idea being we have a file system path that we want to use with file://)
def e_url(str)
  str.b.gsub(/[^a-zA-Z0-9\/_.-]/n) { |byte| '%%%02X' % byte.ord }.force_encoding(Encoding::UTF_8)
end

# Make string suitable for display as HTML, preserve spaces. Set :no_newline_after_br => true
# to cause “\n” to be substituted by “<br>” instead of “<br>\n”
def htmlize(str, opts = {})
  str = str.to_s.gsub("&", "&amp;").gsub("<", "&lt;")
  str = str.gsub(/\t+/, '<span style="white-space:pre;">\0</span>')
  str = str.gsub(/(^ +)|( )( +)/) { "#$2#{'&nbsp;' * ($1 || $3).length}" }
  if opts[:no_newline_after_br].nil?
    str.gsub("\n", "<br>\n")
  else
    str.gsub("\n", "<br>")
  end
end
