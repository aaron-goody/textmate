#!/usr/bin/env tmruby -w
# Diff Selected Files: the two files in TM_SELECTED_FILES as one HTML page,
# every line a link to that line in the old (removed lines) or new file.
#
# Ported from Diff.pl, (c) 2005, Eric Hsu.

require 'shellwords'

def file_url (path)
  'file://' + path.b.gsub(%r{[^A-Za-z0-9/._~-]}n) { |c| '%%%02X' % c.ord }
end

def h (str)
  str.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
end

old_file, new_file = Shellwords.split(ENV['TM_SELECTED_FILES'].to_s)
abort 'Select exactly two files.' unless old_file && new_file

diff = IO.popen([ 'diff', '-s', '-U99999', old_file, new_file ], 'rb', err: File::NULL, &:read)
diff = diff.gsub("\n\\ No newline at end of file\n", "\n")
diff = diff.sub(/\n@.*?\n/, "\n\n") # the (only) hunk header: separates the file names from the text

html = +<<HTML.b
<html><head>
<link rel="stylesheet" type="text/css" href="file://#{ENV['TM_BUNDLE_SUPPORT']}/diff.css" />
<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=utf-8">
</head><body><tt>
HTML
html.chomp!

old_line = new_line = -2 # the ---/+++ lines and the blank line come first
hr_yet = false

h(diff).split("\n").each do |line|
  if new_line == 0 && !hr_yet
    hr_yet = true
    html << '<hr>'
  end

  case line
  when /\A-/
    old_line += 1
    url, n, cls = file_url(old_file), old_line, 'old'
  when /\A\+/
    new_line += 1
    url, n, cls = file_url(new_file), new_line, 'new'
  else # common text: jump to the new version
    old_line += 1
    new_line += 1
    url, n, cls = file_url(new_file), new_line, 'both'
  end
  text = cls == 'both' ? line : line[1..]
  url += "&amp;line=#{n}" if n > 0
  html << %Q{<a href="txmt://open?url=#{url}"><span class="#{cls}">#{text}</span></a><br>}
end

html << "</tt></body></html>\n"
$stdout.binmode
print html
