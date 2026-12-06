#!/usr/bin/env tmruby -s
# encoding: utf-8
# Revert a file after asking; exits with 1 (and no output) when cancelled.

require 'open3'
require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"

abort "Wrong arguments: use -path=«file to revert»" if $path.nil?

hg      = $hg || ENV['TM_HG'] || 'hg'
path    = $path
display = $displayname || File.basename(path)

answer = TextMate::UI.alert(:warning, 'Revert File?', "Do you really want to revert the file “#{display}” and lose all local changes?", 'Revert', 'Cancel')
exit 1 unless answer == 'Revert'

out, status = Open3.capture2e(hg, 'revert', '--', path)
print out
exit status.exitstatus
