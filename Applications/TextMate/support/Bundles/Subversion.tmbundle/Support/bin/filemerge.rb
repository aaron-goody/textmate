#!/usr/bin/env tmruby
# Resolve the text conflict of a file in FileMerge, through opendiff (Xcode’s
# command line interface to FileMerge): left is the incoming version, right
# the local one, the ancestor their common base, and the result goes into the
# file itself. Mark the file resolved afterwards.

require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"
require "#{ENV['TM_BUNDLE_SUPPORT']}/lib/subversion"
require 'tempfile'

abort "Usage: #{File.basename(__FILE__)} file" unless ARGV.size == 1
path = File.expand_path(ARGV.first)
name = File.basename(path)

info = Dir.chdir(File.dirname(path)) { Subversion::Info::XmlParser.new(Subversion.run('info', '--xml', Subversion.esc(name))).info }
conflict = info.entries.first&.text_conflict
files = conflict && [ conflict.cur_base_file, conflict.prev_wc_file, conflict.prev_base_file ]
if files.nil? || files.any?(&:nil?)
  TextMate::UI.alert(:informational, 'No Text Conflict', "“#{name}” has no text conflict to resolve.", 'OK')
  exit
end
left, right, ancestor = files.map { |file| File.expand_path(file, File.dirname(path)) }

# opendiff only returns when the merge window is closed (or fails right
# away, e.g. when Xcode is not installed), so give it a moment and report
# early failures; otherwise leave it running.
opendiff = ENV['TM_OPENDIFF'] || 'opendiff'
log = Tempfile.create('opendiff')
begin
  pid = Process.spawn(opendiff, left, right, '-ancestor', ancestor, '-merge', path, in: File::NULL, [ :out, :err ] => log.path)
rescue SystemCallError => e
  TextMate::UI.alert(:critical, 'Cannot Run opendiff', "#{e.message}\n\nFileMerge comes with Xcode.", 'OK')
  exit
end
status = nil
20.times { break if status = Process.wait2(pid, Process::WNOHANG)&.last; sleep 0.1 }
if status.nil?
  Process.detach(pid)
elsif !status.success?
  TextMate::UI.alert(:critical, 'FileMerge Failed', "#{File.read(log.path).strip}\n\nFileMerge comes with Xcode.".strip, 'OK')
end
log.close
File.unlink(log.path)
