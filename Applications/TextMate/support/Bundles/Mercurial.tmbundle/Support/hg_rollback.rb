#!/usr/bin/env tmruby
# Undo the last transaction (commit, pull, push response, …) with
# `hg rollback`, after showing what it would undo. Rollback is deprecated in
# Mercurial and cannot be undone, so it should not come as a surprise.

require 'open3'
require "#{ENV['TM_SUPPORT_PATH']}/lib/ui"

hg  = ENV['TM_HG'] || 'hg'
dir = ENV['TM_PROJECT_DIRECTORY'] || ENV['TM_DIRECTORY'] || Dir.pwd
env = { 'HGPLAIN' => '1' }

preview, status = Open3.capture2e(env, hg, 'rollback', '--dry-run', chdir: dir)
unless status.success? # e.g. "no rollback information available"
  print preview
  exit
end

answer = TextMate::UI.alert(:warning, 'Undo the Last Transaction?',
                            "hg rollback would do this:\n\n#{preview.strip}\n\nThis cannot be undone.", 'Undo', 'Cancel')
exit unless answer == 'Undo'

out, = Open3.capture2e(env, hg, 'rollback', chdir: dir)
print out
