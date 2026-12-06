# encoding: utf-8

# This file adds features that were present in Ruby 1.8 but that have been
# removed in 1.9. It should only be used on externally run programs.
#
# vendor/rcodetools/lib/rcodetools/xmpfilter.rb assumes String
# is enumerable, and that it has grep and friends.
#
# Tests: Applications/TextMate/tests/bundle_support/test_add_1_8_features.rb

class String
  def grep(*args)
    each_line.grep(*args)
  end

  def reject(&block)
    each_line.reject(&block)
  end

  def map(&block)
    each_line.map(&block)
  end

  def inject(*args, &block)
    each_line.inject(*args, &block)
  end
end
