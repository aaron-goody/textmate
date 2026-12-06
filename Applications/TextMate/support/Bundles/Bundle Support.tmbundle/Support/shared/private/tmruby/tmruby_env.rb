# Loaded by bin/tmruby (through RUBYOPT) before the script runs: undo what
# tmruby did to the environment so that processes the script starts, such
# as the user’s own Ruby, see the user’s Ruby environment again.

# Settle where the embedded Ruby looks for gems while GEM_HOME etc. are unset.
Gem.paths if defined?(Gem)

$LOAD_PATH.reject! { |dir| File.expand_path(dir) == __dir__ }
ENV['RUBYLIB'] = ENV['RUBYLIB'].to_s.split(':').reject { |dir| File.expand_path(dir) == __dir__ }.join(':')
ENV.delete('RUBYLIB') if ENV['RUBYLIB'].empty?
ENV.delete('RUBYOPT')

ENV.keys.grep(/\ATMRUBY_ORIG_/).each do |key|
  ENV[key.delete_prefix('TMRUBY_ORIG_')] = ENV.delete(key)
end
