#!/usr/bin/env tmruby

require 'optparse'
require 'tmpdir'
require File.dirname(__FILE__) + "/../lib/subversion"
require "#{ENV['TM_SUPPORT_PATH']}/lib/tm/process"
require "#{ENV['TM_BUNDLE_SUPPORT']}/lib/operation_helper/revision_chooser"

revision = 'HEAD'
send_to_mate = false

optparser = OptionParser.new do |optparser|
  optparser.banner = "Usage: #{File.basename(__FILE__)} [options] [url]"
  optparser.separator ""
  optparser.separator "Specific options:"
  
  optparser.on("--send-to-mate", "If present, the file will be opened with `mate` instead of sent to STDOUT") do |s|
    send_to_mate = s
  end

  optparser.on("--revision=REVISION", "") do |r|
    revision = r
  end

end

optparser.parse!
target = ARGV.first
if revision == '?'
  revision = Subversion::RevisionChooser.new(target).revision("View revision of “#{File.basename(target)}”:")
  exit 0 if revision.nil?
end
content = Subversion.cat(target, revision)
  
if send_to_mate
  # A private directory, so the file keeps its name (for the grammar) without
  # clobbering another revision of it being viewed.
  name = File.basename(target.sub(/\@.+$/, ''))
  Dir.mktmpdir('tm_svn_cat') do |dir|
    path = File.join(dir, name)
    File.write(path, content)
    out, err = TextMate::Process.run(ENV['TM_MATE'] || 'mate', '-w', '--name', "#{name} (r#{revision})", path)
    abort err if $? != 0
  end
else
  $stdout << content
end