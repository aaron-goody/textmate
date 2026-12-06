#!/usr/bin/env tmruby -s
# encoding: utf-8
# Remove a file from the working copy after asking; exits with 1 (and no
# output) when cancelled.

require 'open3'
require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"

abort "Wrong arguments: use -path=«file to remove»" if $path.nil?

hg      = $hg || ENV['TM_HG'] || 'hg'
path    = $path
display = $displayname || File.basename(path)

answer = TextMate::UI.alert(:warning, 'Remove File?', "Do you really want to remove the file “#{display}” from your working copy?", 'Remove', 'Cancel')
exit 1 unless answer == 'Remove'

out, status = Open3.capture2e(hg, 'remove', '--', path)
print out
exit status.exitstatus
