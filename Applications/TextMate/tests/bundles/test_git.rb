require_relative 'helper'
require 'fileutils'
require 'json'
require 'open3'
require 'shellwords'
require 'stringio'
require 'tmpdir'

# Git bundle: its parsers (ported from the bundle’s former RSpec suite and its
# fixtures), the SCM::Git library against real repositories, and the commands
# run the way TextMate runs them, with $DIALOG and $TM_SCM_COMMIT_WINDOW
# replaced by scripts that answer from a queue.
module GitBundleTest
  BUNDLE   = File.join(BundlesTest::DIR, 'Git.tmbundle')
  SUPPORT  = File.join(BUNDLE, 'Support')
  FIXTURES = File.join(__dir__, 'fixtures', 'git')
  HAVE_GIT = system('git', '--version', out: File::NULL, err: File::NULL)

  ENV['TM_BUNDLE_SUPPORT'] = SUPPORT

  module_function

  def fixture (name)
    File.read(File.join(FIXTURES, name), encoding: 'UTF-8')
  end

  # Keep git away from the developer’s configuration (and TextMate’s
  # variables away from the code under test).
  def isolate_env (home)
    %w[ TM_SELECTED_FILES TM_FILEPATH TM_DIRECTORY TM_PROJECT_DIRECTORY TM_GIT ].each { |name| ENV.delete(name) }
    ENV.update(
      'HOME'                => home,
      'TMPDIR'              => home,
      'GIT_CONFIG_NOSYSTEM' => '1',
      'GIT_CONFIG_GLOBAL'   => File.join(home, '.gitconfig'),
      'GIT_AUTHOR_NAME'     => 'Test User',
      'GIT_AUTHOR_EMAIL'    => 'test@example.com',
      'GIT_COMMITTER_NAME'  => 'Test User',
      'GIT_COMMITTER_EMAIL' => 'test@example.com',
      'GIT_TERMINAL_PROMPT' => '0',
      'LC_CTYPE'            => 'en_US.UTF-8', # as set by TextMate
    )
    %w[ LC_ALL LANG GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE ].each { |name| ENV.delete(name) }
    File.write(File.join(home, '.gitconfig'), "[init]\n\tdefaultBranch = master\n[protocol \"file\"]\n\tallow = always\n")
  end

  def git! (dir, *args)
    out, status = Open3.capture2e('git', *args, chdir: dir)
    raise "git #{args.join(' ')} failed:\n#{out}" unless status.success?
    out
  end

  def write (path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
  end

  def init_repo (dir)
    FileUtils.mkdir_p(dir)
    git!(dir, '-c', 'init.defaultBranch=master', 'init', '-q')
    dir
  end

  def commit_all (dir, message)
    git!(dir, 'add', '-A')
    git!(dir, 'commit', '-q', '-m', message)
  end
end

# The library is loaded into the test process for the parser and library
# tests (the Git commands themselves always run in a subprocess).
# (Quietly: TMVC overrides Hash#filter, and these globals are read unset.)
$VERBOSE, verbose = nil, $VERBOSE
Encoding.default_external = Encoding::UTF_8 # TextMate sets LC_CTYPE=en_US.UTF-8
$debug_mode, $exit_status = false, nil
require File.join(GitBundleTest::SUPPORT, 'environment.rb')
$VERBOSE = verbose

# ===========
# = Parsers =
# ===========

class TestGitParsers < Minitest::Test
  include GitBundleTest

  def setup
    @git = Git.new(:path => '/base')
  end

  def test_parse_status_hash
    expected = {
      'dir/'                                   => '?',
      'new_file_and_added.txt'                 => 'A',
      'small.diff'                             => 'D',
      'directory.txt'                          => '?',
      'project.txt'                            => 'M',
      'app/views/layouts/application.html.erb' => 'R',
    }
    assert_equal expected, @git.parse_status_hash(fixture('status_output.txt'))
  end

  def test_parse_status_sorts_and_maps_statuses
    results = @git.parse_status(fixture('status_output.txt'))
    assert_equal [ '/base/app/views/layouts/application.html.erb', '/base/dir/', '/base/directory.txt',
                   '/base/new_file_and_added.txt', '/base/project.txt', '/base/small.diff' ], results.map { |r| r[:path] }
    assert_equal %w[ R ? ? A M D ], results.map { |r| r[:status][:short] }
    assert_equal 'app/views/layouts/application.html.erb', results.first[:display]
  end

  def test_parse_status_decodes_quoted_file_names
    result = @git.parse_status_hash(%Q{?? "caf\\303\\251 au lait.txt"\n M plain.txt\n})
    assert_equal({ 'café au lait.txt' => '?', 'plain.txt' => 'M' }, result)
    assert_equal Encoding::UTF_8, result.keys.first.encoding
  end

  def test_conflict_markers
    assert @git.file_has_conflict_markers(File.join(FIXTURES, 'conflict.txt'))
    refute @git.file_has_conflict_markers(File.join(FIXTURES, 'log.txt'))
  end

  def test_parse_commit
    result = @git.parse_commit(<<~EOF)
      Created commit ff4ba93: some message
       1 files changed, 2 insertions(+), 0 deletions(-)
      Unrecognized line
    EOF
    assert_equal 'ff4ba93', result[:rev]
    assert_equal 'some message', result[:message]
    assert_equal [ 1, 2, 0 ], result.values_at(:files_changed, :insertions, :deletions)
    assert_equal "Unrecognized line\n", result[:output]
  end

  def test_parse_commit_modern_format
    result = @git.parse_commit("[master 9bd94be] commit msg\n 1 file changed, 1 insertion(+)\n")
    assert_equal [ '9bd94be', 'commit msg' ], result.values_at(:rev, :message)
    assert_equal " 1 file changed, 1 insertion(+)\n", result[:output]
  end

  def test_parse_annotation
    lines = @git.parse_annotation(fixture('annotate.txt'))
    assert_equal 428, lines.size
    line = lines.first
    assert_equal '26e2d189', line[:rev]
    assert_nil line[:filepath]
    assert_equal 'Tim Harper', line[:author]
    assert_equal Time.parse('2008-03-02 00:24:40 -0700'), line[:date]
    assert_equal 'require LIB_ROOT + "/parsers.rb"', line[:text]
  end

  def test_parse_annotation_of_renamed_file
    lines = @git.parse_annotation(fixture('annotate_renamed.txt'))
    assert_equal 428, lines.size
    assert_equal [ '26e2d189', 'Support/lib/git.rb', 'Tim Harper' ], lines.first.values_at(:rev, :filepath, :author)
  end

  def test_parse_annotation_with_boundary_commits
    lines = @git.parse_annotation(fixture('blame.txt'))
    assert_equal '4c47a64', lines.first[:rev]
    assert_equal 'duff', lines.first[:author]
  end

  def test_parse_merge_conflicts
    result = @git.parse_merge(<<~EOF)
      Auto-merged project.txt
      CONFLICT (content): Merge conflict in project.txt
      Auto-merged dude.txt
      CONFLICT (add/add): Merge conflict in dude.txt
      CONFLICT (delete/modify): lib/file.rb deleted in HEAD and modified in release. Version release of lib/file.rb left in tree.
      Auto-merged spec/fixtures/events.yml
      CONFLICT (delete/modify): coso.txt deleted in release and modified in HEAD. Version HEAD of coso.txt left in tree.
      Automatic merge failed; fix conflicts and then commit the result.
    EOF
    assert_equal [ 'project.txt', 'dude.txt', 'lib/file.rb', 'coso.txt' ], result[:conflicts]
    assert_match(/\AAuto-merged project.txt\n/, result[:text])
  end

  def test_parse_log
    entries = @git.parse_log(fixture('log.txt'))
    assert_equal 5, entries.size
    entry = entries.first
    assert_equal '2762e1264c439dced7f05eacd33fc56499b8b779', entry[:rev]
    assert_equal 'Tim Harper <timcharper@domain.com>', entry[:author]
    assert_equal Time.parse('Mon Feb 4 07:51:25 2008 -0700'), entry[:date]
    assert_equal "bugfix - diff was not parsing the index line sometimes because it varies on deleted files\n\nmade more failproof", entry[:msg]
  end

  def test_parse_log_with_diffs
    diff = @git.parse_log(fixture('log_with_diffs.txt')).first[:diff].first
    assert_equal 'Commands/Browse Annotated File (blame).tmCommand', diff[:left][:file_path]
    assert_equal 'Commands/Browse Annotated File (blame).tmCommand', diff[:right][:file_path]
    assert_equal 19, diff[:lines].size
  end

  def test_parse_diff
    results = @git.parse_diff(fixture('changed_files.diff'))
    assert_equal [ 'Support/lib/commands/diff.rb', 'Support/lib/formatters/diff.rb' ], results.map { |r| r[:left][:file_path] }
    assert_equal [ 'Support/lib/commands/diff.rb', 'Support/lib/formatters/diff.rb' ], results.map { |r| r[:right][:file_path] }
    assert_equal '100644', results.first[:mode]

    lines = results.first[:lines]
    assert_equal [ *5..7, 8, *[ nil ] * 20, 9, 10, 'EOF' ], lines.map { |l| l[:ln_left] }
    assert_equal [ *5..7, nil, *8..27, 28, 29, 'EOF' ], lines.map { |l| l[:ln_right] }
    assert_equal 'No newline at end of file', lines.last[:text]
  end

  def test_parse_diff_with_cut
    lines = @git.parse_diff(fixture('changed_files_with_break.diff')).first[:lines]
    assert_includes lines.map { |l| l[:type] }, :cut
  end

  def test_parse_diff_eof_on_the_side_with_line_numbers
    eof = @git.parse_diff(fixture('new_line_at_end.diff')).first[:lines].find { |l| l[:type] == :eof }
    assert_equal 'EOF', eof[:ln_left]
    assert_nil eof[:ln_right]
  end

  def test_parse_small_diff
    lines = @git.parse_diff(fixture('small.diff')).first[:lines]
    assert_equal [ 1, 'EOF', nil, nil, nil, nil ], lines.map { |l| l[:ln_left] }
    assert_equal [ nil, nil, 1, 2, 3, 'EOF' ], lines.map { |l| l[:ln_right] }
  end

  def test_parse_diff_new_and_deleted_submodules
    results = @git.parse_diff(fixture('submodules.diff'))
    assert_equal [ :new, '160000' ], results[0].values_at(:status, :mode)
    assert_equal [ :deleted, '160000' ], results[1].values_at(:status, :mode)
  end

  def test_parse_diff_check
    result = @git.parse_diff_check("a.txt:2: trailing whitespace.\n+TWO  \n")
    assert_equal [ { :file_path => 'a.txt', :file_line => '2', :warning => 'trailing whitespace.', :lines => [ { :type => :insertion, :text => 'TWO  ' } ] } ], result
  end

  PUSH_1_5_3 = <<~EOF
    updating 'refs/heads/mybranch'
      from f0f27c95b7cdf4ca3b56ecb3c54ef3364133eb6a
      to   d8b368361ebdf2c51b78f7cfdae5c3044b23d189
     Also local refs/remotes/satellite/mybranch
    updating 'refs/heads/satellite'
      from 60a254470cd97af3668ed4d6405633af850139c6
      to   746fba2424e6b94570fc395c472805625ab2ed25
     Also local refs/remotes/satellite/satellite
    Generating pack...
    Done counting 6 objects.
    Deltifying 6 objects...
      16% (1/6) done\r 33% (2/6) done\r 50% (3/6) done\r 66% (4/6) done\r 83% (5/6) done\r 100% (6/6) done
    Writing 6 objects...
      16% (1/6) done\r 33% (2/6) done\r 50% (3/6) done\r 66% (4/6) done\r 83% (5/6) done\r 100% (6/6) done
    Total 6 (delta 1), reused 0 (delta 0)
    refs/heads/satellite: 60a254470cd97af3668ed4d6405633af850139c6 -> 746fba2424e6b94570fc395c472805625ab2ed25
    refs/heads/mybranch: f0f27c95b7cdf4ca3b56ecb3c54ef3364133eb6a -> d8b368361ebdf2c51b78f7cfdae5c3044b23d189
  EOF

  def test_process_push_progress
    @git.instance_variable_set(:@version, '1.5.3')
    started, finished, progress = {}, {}, Hash.new { |h, k| h[k] = [] }
    @git.process_push(StringIO.new(PUSH_1_5_3),
      :start    => lambda { |state, count| started[state] = count },
      :progress => lambda { |state, percent, index, count| progress[state] << [ percent, index, count ] },
      :end      => lambda { |state, _count| finished[state] = true })
    %w[ Deltifying Writing ].each do |state|
      assert_equal 6, started[state]
      assert_equal [ 0, 16, 33, 50, 66, 83, 100 ], progress[state].map { |p| p[0] }
      assert_equal (0..6).to_a, progress[state].map { |p| p[1] }
      assert finished[state]
    end
  end

  def test_process_push_revisions
    @git.instance_variable_set(:@version, '1.5.3')
    output = @git.process_push(StringIO.new(PUSH_1_5_3))
    assert_equal({
      'refs/heads/satellite' => %w[ 60a254470cd97af3668ed4d6405633af850139c6 746fba2424e6b94570fc395c472805625ab2ed25 ],
      'refs/heads/mybranch'  => %w[ f0f27c95b7cdf4ca3b56ecb3c54ef3364133eb6a d8b368361ebdf2c51b78f7cfdae5c3044b23d189 ],
    }, output[:pushes])
    assert @git.process_push(StringIO.new("Everything up-to-date\n"))[:nothing_to_push]
  end

  def test_process_push_1_5_4_3
    @git.instance_variable_set(:@version, '1.5.4.3')
    progress = Hash.new { |h, k| h[k] = [] }
    output = @git.process_push(StringIO.new(fixture('push_1_5_4_3_output.txt')),
      :progress => lambda { |state, percent, index, count| progress[state] << [ percent, index, count ] })
    assert_equal [ [ 50, 1, 2 ], [ 100, 2, 2 ] ], progress['Compressing']
    assert_equal [ [ 33, 1, 3 ], [ 66, 2, 3 ], [ 100, 3, 3 ] ], progress['Writing']
    assert_equal %w[ 865f920 f9ca10d ], output[:pushes]['asdf']
    assert_nil output[:pushes]['master']
  end

  def stub_current_branch (name)
    branch = Struct.new(:current_name).new(name)
    @git.define_singleton_method(:branch) { branch }
  end

  def test_process_pull_1_5_3
    stub_current_branch('master')
    started, finished, progress = {}, {}, Hash.new { |h, k| h[k] = [] }
    output = @git.process_pull(StringIO.new(<<~EOF),
      Unpacking 6 objects...
       16% (1/6) done\r 33% (2/6) done\r 50% (3/6) done\r 66% (4/6) done\r 83% (5/6) done\r 100% (6/6) done
      * refs/remotes/origin/master: fast forward to branch 'master' of /Users/timcharper/projects/origin
        old..new: a58264f..89e8f37
      * refs/remotes/origin/mybranch: storing branch 'mybranch' of /Users/timcharper/projects/origin
        commit: d8b3683
    EOF
      :start    => lambda { |state, count| started[state] = count },
      :progress => lambda { |state, percent, index, count| progress[state] << [ percent, index, count ] },
      :end      => lambda { |state, _count| finished[state] = true })
    assert_equal 6, started['Unpacking']
    assert_equal [ 0, 16, 33, 50, 66, 83, 100 ], progress['Unpacking'].map { |p| p[0] }
    assert finished['Unpacking']
    assert_equal({ 'refs/remotes/origin/master' => %w[ a58264f 89e8f37 ], 'refs/remotes/origin/mybranch' => %w[ d8b3683^ d8b3683 ] }, output[:pulls])
    assert @git.process_pull(StringIO.new("Already up-to-date.\n"))[:nothing_to_pull]
  end

  def test_process_pull_1_5_4_3
    stub_current_branch('master')
    progress = Hash.new { |h, k| h[k] = [] }
    output = @git.process_pull(StringIO.new(fixture('pull_1_5_4_3_output.txt')),
      :progress => lambda { |state, percent, index, count| progress[state] << [ percent, index, count ] })
    assert_equal [ 16, 33, 50, 66, 83, 100 ], progress['Compressing'].map { |p| p[0] }
    assert_equal (1..6).to_a, progress['Compressing'].map { |p| p[1] }
    assert_equal %w[ dc29d3d 05f9ad9 ], output[:pulls]['asdf']
    assert_equal %w[ 791a587 4bfc230 ], output[:pulls]['master']
  end

  def test_process_fetch
    output = @git.process_fetch(StringIO.new(fixture('fetch_1_5_4_3_output.txt')))
    refute_empty output[:fetches]
    output[:fetches].each_value { |revs| assert_equal 2, revs.size }
  end

  def test_stream_lines_are_utf8_with_invalid_bytes_replaced
    lines = []
    StreamProgressMethods.each_line_from_stream(StringIO.new("caf\xC3\xA9\rna\xEFve\n".b)) { |line| lines << line }
    assert_equal [ "café\r", "na�ve\n", '' ], lines
    assert lines.all? { |line| line.encoding == Encoding::UTF_8 }
  end
end
# ================
# = TMVC helpers =
# ================
# =========================

class TestGitTmvc < Minitest::Test
  include HtmlHelpers

  def resource_url (arg)
    arg
  end

  def test_hash_helpers
    h = { :author => 1, 'date' => 1 }
    h.stringify_keys!
    assert_equal %w[ author date ], h.keys.sort
    assert_equal({ :a => 1 }, { :a => 1, :b => 2 }.filter(:a))
    assert_equal({ :a => 1 }, { :a => 1, :b => 2 }.reject(:b))
    # the built-in block forms still work
    assert_equal({ :b => 2 }, { :a => 1, :b => 2 }.filter { |_k, v| v > 1 })
    assert_equal({ :a => 1 }, { :a => 1, :b => 2 }.reject { |_k, v| v > 1 })
  end

  def test_string_helpers
    assert_equal 'Controllers::ApplicationController', 'controllers/application_controller'.classify
    assert_equal 'ApplicationController', 'application_controller'.classify
    assert_equal 'application_controller', 'ApplicationController'.underscore
    assert_equal 'controllers/application_controller', 'Controllers::ApplicationController'.underscore
    assert_equal String, 'String'.constantize
  end

  def test_html_helpers
    assert_equal '<script src="prototype.js" type="text/javascript"></script>', javascript_include_tag('prototype.js')
    assert_equal %q!{action: "index", controller: "log", param: "Grand \"old\" time"}!, options_for_javascript(:controller => 'log', :action => 'index', :param => 'Grand "old" time')
    assert_equal %q(dispatch_streaming('iframe', {params: {action: "create", controller: "submodule"}, on_complete: function() { alert('done') }})),
      remote_function(:update_streaming => 'iframe', :params => { :controller => 'submodule', :action => 'create' }, :on_complete => "alert('done')")
    assert_equal %q(<a href="javascript:void(0)" onclick="alert('Hi!');">click</a>), link_to_function('click', "alert('Hi!');")
    assert_equal '{a: {b: "1"}}', options_for_javascript(:a => { :b => 1 })
    assert_equal %q{<input class="commit_button" name="Commit" type="button" value="Commit"></input>}, button_tag('Commit', :class => 'commit_button')
    assert_equal %q{<a href="txmt://open?url=file:///hello&amp;line=10">text</a>}, link_to_textmate('text', '/hello', 10)
    assert_equal %q{<option value='b' selected='true' data-filepath=''>&lt;B></option>}, options_for_select([ [ 'a', 'a', nil ], [ '<B>', 'b', nil ] ], 'b').sub(/\A.*?(?=<option value='b')/, '')
    assert_equal '<script src="prototype.js" type="javascript"></script>', content_tag(:script, '', :type => 'javascript', :src => 'prototype.js')
  end
end

# ===================================
# = SCM::Git with a real repository =
# ===================================

class TestGitLibrary < Minitest::Test
  include GitBundleTest

  def setup
    skip 'git not installed' unless HAVE_GIT
    @tmp  = Dir.mktmpdir('git-bundle-test')
    @saved_env = ENV.to_h
    isolate_env(@tmp)
    # a path with a space (see test_non_ascii_project_path)
    @repo = init_repo(File.join(File.realpath(@tmp), 'my repo'))
    write(File.join(@repo, 'a.txt'), "one\ntwo\n")
    write(File.join(@repo, 'latin1.txt'), "caf\xE9\n".b)
    commit_all(@repo, 'First commit')
    ENV['TM_PROJECT_DIRECTORY'] = @repo
    @git = Git.new
  end

  def teardown
    ENV.replace(@saved_env) if @saved_env
    FileUtils.rm_rf(@tmp) if @tmp
  end

  def test_path_and_git_dir
    assert_equal @repo, @git.path
    assert_equal File.join(@repo, '.git'), @git.git_dir
    assert_equal 'sub/x.txt', @git.relative_path_for(File.join(@repo, 'sub/x.txt'))
  end

  def test_non_ascii_project_path
    repo = init_repo(File.join(File.realpath(@tmp), 'prøject'))
    write(File.join(repo, 'ä.txt'), "ä\n")
    commit_all(repo, 'Ä')
    write(File.join(repo, 'ä.txt'), "äh\n")
    ENV['TM_PROJECT_DIRECTORY'] = repo
    git = Git.new
    assert_equal repo, git.path
    assert_equal [ File.join(repo, 'ä.txt') ], git.status.map { |s| s[:path] }
    assert_equal [ 'äh' ], git.diff(:path => repo, :since => 'HEAD').first[:lines].select { |l| l[:type] == :insertion }.map { |l| l[:text] }
    result = git.commit('Ünïcode message', [ 'ä.txt' ])
    assert_equal 'Ünïcode message', result[:message]
    git.branch.create('brånch')
    assert_includes git.branch.names(:local), 'brånch'
  end

  def test_status
    write(File.join(@repo, 'a.txt'), "one\nTWO\n")
    write(File.join(@repo, 'new fïle.txt'), "new\n")
    File.delete(File.join(@repo, 'latin1.txt'))
    statuses = @git.status
    assert_equal [ File.join(@repo, 'a.txt'), File.join(@repo, 'latin1.txt'), File.join(@repo, 'new fïle.txt') ], statuses.map { |s| s[:path] }
    assert_equal %w[ M D ? ], statuses.map { |s| s[:status][:short] }
    assert_equal [ File.join(@repo, 'a.txt') ], @git.status(File.join(@repo, 'a.txt')).map { |s| s[:path] }
    refute @git.clean_directory?
  end

  def test_initial_commit_pending
    refute @git.initial_commit_pending?
    other = init_repo(File.join(@tmp, 'empty'))
    assert Git.new(:path => other).initial_commit_pending?
  end

  def test_diff_with_context_lines_and_invalid_utf8
    write(File.join(@repo, 'a.txt'), "one\nTWO  \nthree\n")
    write(File.join(@repo, 'latin1.txt'), "caf\xE9 au lait\n".b)
    results = @git.diff(:path => @repo, :since => 'HEAD', :context_lines => '1')
    assert_equal [ 'a.txt', 'latin1.txt' ], results.map { |r| r[:right][:file_path] }
    a = results.first[:lines]
    assert_equal [ [ nil, 'one' ], [ :deletion, 'two' ], [ :insertion, 'TWO  ' ], [ :insertion, 'three' ] ], a.map { |l| [ l[:type], l[:text] ] }
    assert_equal [ :deletion, "caf�" ], results.last[:lines].first.values_at(:type, :text)

    check = @git.diff_check(:path => @repo, :since => 'HEAD')
    assert_equal [ [ 'a.txt', '2' ] ], check.map { |c| c.values_at(:file_path, :file_line) }
  end

  def test_show_keeps_bytes
    assert_equal "caf\xE9\n".b, @git.show(File.join(@repo, 'latin1.txt'), 'HEAD').b
    tmp = @git.show_to_tmp_file(File.join(@repo, 'latin1.txt'), 'HEAD')
    assert_equal "caf\xE9\n".b, File.binread(tmp)
  end

  def test_commit_and_log
    write(File.join(@repo, 'a.txt'), "one\ntwo\nthree\n")
    result = @git.commit("Second commit\n\nWith a body ‘quoted’", [ 'a.txt' ])
    assert_match(/\A\h{7,}\z/, result[:rev])
    assert_equal 'Second commit', result[:message]

    entries = @git.log(:path => '.', :limit => 10)
    assert_equal [ "Second commit\n\nWith a body ‘quoted’", 'First commit' ], entries.map { |e| e[:msg].chomp }
    assert_equal 'Test User <test@example.com>', entries.first[:author]
    assert_kind_of Time, entries.first[:date]
    assert entries.first[:rev].start_with?(result[:rev])

    with_diff = @git.log(:path => '.', :limit => 1, :with_log => true).first
    assert_equal [ 'a.txt' ], with_diff[:diff].map { |d| d[:right][:file_path] }

    revs = @git.log(:revisions => [ "#{result[:rev]}^", result[:rev] ])
    assert_equal [ 'Second commit' ], revs.map { |e| e[:msg].lines.first.chomp }
  end

  def test_annotate
    write(File.join(@repo, 'a.txt'), "one\nchanged\n")
    commit_all(@repo, 'Change a')
    write(File.join(@repo, 'a.txt'), "one\nchanged\nuncommitted\n")
    lines = @git.annotate(File.join(@repo, 'a.txt'))
    assert_equal [ 1, 2, 3 ], lines.map { |l| l[:ln] }
    assert_equal %w[ one changed uncommitted ], lines.map { |l| l[:text] }
    assert_equal [ 'Test User', 'Test User', '-none-' ], lines.map { |l| l[:author] }
    assert_equal '-current-', lines.last[:rev]
    refute_equal lines[0][:rev], lines[1][:rev]

    older = @git.annotate(File.join(@repo, 'a.txt'), lines[0][:rev])
    assert_equal %w[ one two ], older.map { |l| l[:text] }
  end

  def test_branches
    assert_equal 'master', @git.branch.current_name
    assert_equal 'refs/heads/master', @git.branch.current_name(:long)
    @git.branch.create('feature/x')
    assert_equal [ 'feature/x', 'master' ], @git.branch.names(:local)
    assert @git.branch.all(:local).first.local?
    assert_equal 'master', @git.branch.current.name

    assert_match(/Switched to branch 'feature\/x'/, @git.branch.switch('feature/x'))
    assert_equal 'feature/x', Git.new.branch.current_name
    write(File.join(@repo, 'b.txt'), "b\n")
    commit_all(@repo, 'On feature')
    assert_equal :ahead, @git.branch.compare_status('feature/x', 'master')
    assert_equal :behind, @git.branch.compare_status('master', 'feature/x')

    git!(@repo, 'checkout', '-q', '--detach')
    assert_nil Git.new.branch.current_name
  end

  def test_delete_local_branch
    git!(@repo, 'branch', 'gone')
    result = @git.branch.delete('gone')
    assert_equal :success, result[:outcome], result[:output]
  end

  def test_merge_with_conflict
    git!(@repo, 'checkout', '-q', '-b', 'other')
    write(File.join(@repo, 'a.txt'), "one\nother\n")
    commit_all(@repo, 'Other side')
    git!(@repo, 'checkout', '-q', 'master')
    write(File.join(@repo, 'a.txt'), "one\nmaster\n")
    commit_all(@repo, 'Master side')

    result = @git.merge('other')
    assert_equal [ 'a.txt' ], result[:conflicts]
    assert_equal [ [ File.join(@repo, 'a.txt'), 'C' ] ], @git.status.map { |s| [ s[:path], s[:status][:short] ] }
    assert_match(/Merge branch 'other'/, @git.merge_message)
  end

  def test_stash
    write(File.join(@repo, 'a.txt'), "one\nstashed\n")
    @git.stash.save('my wip')
    write(File.join(@repo, 'a.txt'), "one\nstashed again\n")
    @git.stash.save('')
    list = @git.stash.list
    assert_equal [ 0, 1 ], list.map { |s| s[:id] }
    assert_equal 'stash@{1}', list.last[:name]
    assert_match(/my wip/, list.last[:description])
    diff = @git.stash.diff(list.last[:name])
    assert_equal [ 'stashed' ], diff.first[:lines].select { |l| l[:type] == :insertion }.map { |l| l[:text] }
    @git.stash.pop(list.last[:name])
    assert_equal "one\nstashed\n", File.read(File.join(@repo, 'a.txt'))
    @git.stash.clear
    assert_empty @git.stash.list
  end

  def test_config
    assert_nil @git.config['git-tmbundle.log.limit']
    assert_equal 100, @git.config.log_limit
    @git.config[:local, 'git-tmbundle.log.limit'] = '5'
    assert_equal '5', @git.config['git-tmbundle.log.limit']
    @git.config[:global, 'git-tmbundle.show-diff-check'] = 'yes'
    assert @git.config.show_diff_check?
    assert_equal 'yes', @git.config[:global, 'git-tmbundle.show-diff-check']
    @git.config[:local, 'git-tmbundle.log.limit'] = nil
    assert_nil @git.config[:local, 'git-tmbundle.log.limit']
    assert_raises(RuntimeError) { @git.config[:boogy, 'x.y'] }
  end

  def test_list_files
    write(File.join(@repo, '.git/info/exclude'), "*.ignored\n")
    write(File.join(@repo, 'untracked.txt'), "u\n")
    write(File.join(@repo, 'skip.ignored'), "i\n")
    assert_equal [ 'untracked.txt' ], @git.list_files(@repo, :type => 'o')
  end

  def test_remotes_push_pull_fetch
    remote = File.join(@tmp, 'remote.git')
    git!(@tmp, 'clone', '-q', '--bare', @repo, remote)
    git!(@repo, 'remote', 'add', 'origin', remote)
    git!(@repo, 'fetch', '-q', 'origin')
    git!(@repo, 'branch', '-q', '--set-upstream-to=origin/master')

    assert_equal [ 'origin' ], @git.remote.names
    assert_equal 'refs/remotes/origin/', @git.remote['origin'].remote_branch_prefix
    assert_equal 'origin/master', @git.remote['origin'].remote_branch_name_for('master')
    assert_includes @git.branch.names(:remote), 'origin/master'
    branch = @git.branch.current
    assert_equal 'origin', branch.remote_name
    assert_equal 'origin/master', branch.tracking_branch_name
    assert_equal :same, branch.tracking_status

    write(File.join(@repo, 'a.txt'), "pushed\n")
    commit_all(@repo, 'To push')
    assert_equal :ahead, Git.new.branch.current.tracking_status
    output = @git.push('origin', :branch => 'master')
    assert_equal [ 'master' ], output[:pushes].keys, output[:text]
    assert_equal 2, output[:pushes]['master'].size
    assert @git.push('origin', :branch => 'master')[:nothing_to_push]

    # someone else pushes
    other = File.join(@tmp, 'other')
    git!(@tmp, 'clone', '-q', remote, other)
    write(File.join(other, 'a.txt'), "from other\n")
    commit_all(other, 'From other')
    git!(other, 'push', '-q', 'origin', 'master')

    output = @git.fetch('origin')
    assert_equal [ 'master' ], output[:fetches].keys, output[:text]
    output = @git.pull('origin', 'origin/master')
    refute_empty output[:text]
    assert_equal "from other\n", File.read(File.join(@repo, 'a.txt'))

    # a remote branch with a “/” in its name
    git!(@repo, 'push', '-q', 'origin', 'master:feature/x')
    git!(@repo, 'fetch', '-q', 'origin')
    result = @git.branch.delete('origin/feature/x', :branch_type => :remote)
    assert_equal [ :success, 'origin', 'feature/x' ], result.values_at(:outcome, :remote, :branch), result[:output]
    assert_equal "master\n", git!(remote, 'branch', '--format=%(refname:short)')
  end

  def test_submodules
    sub = init_repo(File.join(@tmp, 'sub'))
    write(File.join(sub, 's.txt'), "s\n")
    commit_all(sub, 'Sub')
    git!(@repo, 'submodule', 'add', '-q', sub, 'vendor/sub')
    commit_all(@repo, 'Add submodule')
    modules = @git.submodule.all
    assert_equal [ 'vendor/sub' ], modules.map(&:path)
    refute modules.first.modified?
    assert_equal modules.first.revision, modules.first.current_revision
  end
end

# =======================================
# = Commands, run like TextMate does it =
# =======================================

class TestGitCommands < Minitest::Test
  include GitBundleTest

  OK_EXIT = [ 0, *200..207 ]

  FAKE_DIALOG = <<~'RUBY'
    require 'json'
    require "#{ENV['TM_SUPPORT_PATH']}/lib/osx/plist"
    File.open(ENV['GIT_TEST_DIALOG_LOG'], 'a') { |f| f.puts ARGV.to_json }
    answer = lambda do
      queue = JSON.parse(File.read(ENV['GIT_TEST_DIALOG_QUEUE']))
      abort "fake dialog: nothing queued for #{ARGV.inspect}" if queue.empty?
      File.write(ENV['GIT_TEST_DIALOG_QUEUE'], JSON.generate(queue.drop(1)))
      queue.first
    end
    case ARGV[0]
    when 'nib'
      if ARGV[1] == '--load'
        print 'token' # (Dialog2 prints no newline)
      else
        value = answer.call
        print({ 'eventInfo' => value.nil? ? {} : { 'returnArgument' => value } }.to_plist)
      end
    when 'alert' then print({ 'buttonClicked' => answer.call }.to_plist)
    when 'menu'  then print({ '_index' => answer.call }.to_plist)
    when '-a'    then STDIN.read; print 'token' # asynchronous nib: load,
    when '-w'    then print answer.call.to_plist # wait for input,
    when '-x'    then nil                        # close
    else abort "fake dialog: unsupported #{ARGV.inspect}"
    end
  RUBY

  FAKE_COMMIT_WINDOW = <<~'RUBY'
    File.write(ENV['GIT_TEST_COMMIT_WINDOW_LOG'], ARGV.join("\n"))
    print File.read(ENV['GIT_TEST_COMMIT_WINDOW_OUTPUT'])
  RUBY

  def setup
    skip 'git not installed' unless HAVE_GIT
    @tmp = File.realpath(Dir.mktmpdir('git-bundle-test'))
    @saved_env = ENV.to_h
    isolate_env(@tmp)
    @repo = init_repo(File.join(@tmp, 'my repo'))
    write(File.join(@repo, 'a.txt'), "one\ntwo\n")
    write(File.join(@repo, 'b.txt'), "b\n")
    commit_all(@repo, 'First commit')

    @dialog_queue = File.join(@tmp, 'dialog-queue.json')
    @dialog_log   = File.join(@tmp, 'dialog-log')
    File.write(@dialog_queue, '[]')
    File.write(@dialog_log, '')
    @dialog = script('dialog', FAKE_DIALOG)
    @commit_window = script('commit-window', FAKE_COMMIT_WINDOW)
  end

  def teardown
    ENV.replace(@saved_env) if @saved_env
    FileUtils.rm_rf(@tmp) if @tmp
  end

  def script (name, code)
    path = File.join(@tmp, name)
    File.write(path, "#!#{RbConfig.ruby}\n#{code}")
    File.chmod(0755, path)
    path
  end

  def answers (*values)
    File.write(@dialog_queue, JSON.generate(values))
  end

  def dialog_calls
    File.readlines(@dialog_log).map { |line| JSON.parse(line) }
  end

  # Run a command of the bundle with the environment TextMate gives it.
  # Deprecation warnings (e.g. mutating string literals) fail the run.
  def run_command (name, env: {}, stdin: '')
    item = OSX::PropertyList.load(File.binread(File.join(BUNDLE, 'Commands', "#{name}.tmCommand")))
    path = script('command', item['command'])
    env = {
      'PATH'                => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}",
      'TM_BUNDLED_RUBY'     => RbConfig.ruby,
      'TM_SUPPORT_PATH'     => BundleSupportTest::SUPPORT,
      'TM_BUNDLE_SUPPORT'   => SUPPORT,
      'TM_PROJECT_DIRECTORY' => @repo,
      'TM_DIRECTORY'        => @repo,
      'DIALOG'              => @dialog,
      'GIT_TEST_DIALOG_QUEUE' => @dialog_queue,
      'GIT_TEST_DIALOG_LOG' => @dialog_log,
      'TM_SCM_COMMIT_WINDOW' => @commit_window,
      'RUBYOPT'             => '-W:deprecated',
    }.merge(env)
    out, err, status = Open3.capture3(env, path, stdin_data: stdin, chdir: @repo)
    out = out.force_encoding('UTF-8')
    assert_includes OK_EXIT, status.exitstatus, "#{name} failed (#{status.exitstatus}):\n#{err}\n#{out}"
    assert_empty err, "#{name} wrote to stderr:\n#{err}"
    refute_match(/\b(?:Error|Exception)\b.*\.rb:\d+/, out, "#{name} output contains a backtrace")
    [ out, status.exitstatus ]
  end

  def head
    git!(@repo, 'rev-parse', '--abbrev-ref', 'HEAD').chomp
  end

  def test_status
    write(File.join(@repo, 'a.txt'), "one\nTWO\n")
    write(File.join(@repo, 'new file.txt'), "new\n")
    out, = run_command('Status')
    assert_match(/<h2>Status for ‘.*my repo’ on branch ‘master’<\/h2>/, out)
    assert_match(%r{>\s*M\s*</span>.*?a\.txt</a>}m, out)
    assert_match(%r{>\s*\?\s*</span>.*?new file\.txt</a>}m, out)
    assert_includes out, '<html>'
  end

  def test_status_with_non_ascii_file_name
    write(File.join(@repo, 'nüw.txt'), "new\n")
    begin
      out, = run_command('Status')
    rescue Minitest::Assertion => e
      raise unless e.message.include?('Encoding::CompatibilityError')
      skip 'Bundle Support’s e_sh fails on non-ASCII text (used for links in the HTML output)'
    end
    assert_match(%r{>\s*\?\s*</span>.*?nüw\.txt</a>}m, out)
  end

  def test_show_uncommitted_changes
    write(File.join(@repo, 'a.txt'), "one\nTWO  \n")
    out, = run_command('Show Uncommitted Changes')
    assert_match(/Uncommitted Changes for ‘\.\/’ on branch ‘master’/, out)
    assert_includes out, '<td class="code del">two</td>'
    assert_match(%r{<td class="code ins">TWO<span class="trailing-whitespace">  </span></td>}, out)
    assert_includes File.read(File.join(@tmp, 'output.diff')), '+TWO  '
  end

  def test_show_log
    write(File.join(@repo, 'a.txt'), "one\ntwo\nthree\n")
    commit_all(@repo, "Add <three>")
    out, = run_command('Show Log', env: { 'TM_SELECTED_FILES' => Shellwords.join([ File.join(@repo, 'a.txt') ]) })
    assert_includes out, '<h2>Log entries</h2>'
    assert_includes out, 'Add &lt;three>'
    assert_includes out, 'First commit'
    assert_match(/committed by\s*<strong>Test User &lt;test@example.com&gt;|committed by\s*<strong>Test User <test@example.com>/, out)
  end

  def test_annotate
    write(File.join(@repo, 'a.txt'), "one\nchanged\n")
    commit_all(@repo, 'Change a')
    out, = run_command('Browse Annotated File (blame)', env: { 'TM_FILEPATH' => File.join(@repo, 'a.txt'), 'TM_SELECTION' => '2:1' })
    assert_includes out, 'Annotations for ‘a.txt’ on branch ‘master’'
    assert_includes out, '<tr id="line-2">'
    assert_match(/class="code selected">changed</, out)
    assert_match(/<option value='\h{8}' [^>]*>\h{8} - .* - Test User &lt;test@example.com> - Change a<\/option>/, out)
  end

  def test_add_to_index
    write(File.join(@repo, 'c.txt'), "c\n")
    out, status = run_command('Add files to the index', env: { 'TM_FILEPATH' => File.join(@repo, 'c.txt') })
    assert_equal 206, status
    assert_equal "Added 'c.txt' to the index\n", out
    assert_equal "A  c.txt\n", git!(@repo, 'status', '--porcelain')
  end

  def test_commit
    write(File.join(@repo, 'a.txt'), "one\ntwo\nthree\n")
    write(File.join(@repo, 'new.txt'), "new\n")
    File.delete(File.join(@repo, 'b.txt'))
    File.write(output = File.join(@tmp, 'commit-output'), Shellwords.join([ '-m', 'Commit “it”', 'a.txt', 'b.txt', 'new.txt' ]))
    out, = run_command('Commit', env: { 'GIT_TEST_COMMIT_WINDOW_OUTPUT' => output, 'GIT_TEST_COMMIT_WINDOW_LOG' => File.join(@tmp, 'cw-log') })
    args = File.read(File.join(@tmp, 'cw-log')).split("\n")
    assert_includes args, '--status'
    assert_equal 'M:D:?', args[args.index('--status') + 1]
    assert_includes out, 'Committing Files in ‘./’ on branch ‘master’'
    assert_includes out, '<li>new.txt</li>'
    assert_includes out, 'Diff of committed changes'
    assert_includes out, '<td class="code ins">three</td>'
    assert_equal "Commit “it”\n", git!(@repo, 'log', '-1', '--format=%B').sub(/\n+\z/, "\n")
    assert_equal '', git!(@repo, 'status', '--porcelain')
  end

  def test_amend
    File.write(output = File.join(@tmp, 'commit-output'), Shellwords.join([ '-m', 'Amended' ]))
    out, = run_command('Amend Last Commit', env: { 'GIT_TEST_COMMIT_WINDOW_OUTPUT' => output, 'GIT_TEST_COMMIT_WINDOW_LOG' => File.join(@tmp, 'cw-log') })
    args = File.read(File.join(@tmp, 'cw-log')).split("\n")
    assert_equal 'First commit', args[args.index('--log') + 1].chomp
    assert_includes out, 'Amending the commit'
    assert_equal "Amended\n", git!(@repo, 'log', '--format=%s')
  end

  def test_initial_commit
    repo = init_repo(File.join(@tmp, 'fresh'))
    write(File.join(repo, 'first.txt'), "first\n")
    out, = run_command('Amend Last Commit', env: { 'TM_PROJECT_DIRECTORY' => repo, 'TM_DIRECTORY' => repo })
    assert_includes out, 'Nothing to amend.'

    File.write(output = File.join(@tmp, 'commit-output'), Shellwords.join([ '-m', 'Initial', 'first.txt' ]))
    out, = run_command('Commit', env: { 'TM_PROJECT_DIRECTORY' => repo, 'TM_DIRECTORY' => repo, 'GIT_TEST_COMMIT_WINDOW_OUTPUT' => output, 'GIT_TEST_COMMIT_WINDOW_LOG' => File.join(@tmp, 'cw-log') })
    assert_includes out, '<li>first.txt</li>'
    assert_equal "Initial\n", git!(repo, 'log', '--format=%s')
  end

  def test_switch_create_and_delete_branch
    answers('topic')
    run_command('Create Branch')
    assert_equal 'topic', head

    answers([ 'master' ])
    out, = run_command('Switch to Branch')
    assert_match(/Switched to branch .master./, out)
    assert_equal 'master', head
    model = dialog_calls.reverse.find { |args| args.include?('--model') }.then { |args| OSX::PropertyList.load(args[args.index('--model') + 1]) }
    assert_equal [ 'Switch to Branch', [ 'topic', 'master' ] ], model.values_at('title', 'items')

    answers([ 'topic' ], 0) # pick the branch, then “OK” in the success alert
    run_command('Delete Branch')
    assert_equal "* master\n", git!(@repo, 'branch')
    assert_equal 'Success', dialog_calls.last[dialog_calls.last.index('--title') + 1]
  end

  def test_merge
    git!(@repo, 'checkout', '-q', '-b', 'other')
    write(File.join(@repo, 'a.txt'), "one\nother\n")
    commit_all(@repo, 'Other side')
    git!(@repo, 'checkout', '-q', 'master')
    write(File.join(@repo, 'a.txt'), "one\nmaster\n")
    commit_all(@repo, 'Master side')

    answers([ 'other' ])
    out, = run_command('Merge')
    assert_includes out, '<h2>Merging other into master</h2>'
    assert_includes out, 'Conflicts - resolve each of the following then commit'
    assert_match(%r{<a href="txmt://open\?url=file://.*/a\.txt&amp;line=">a\.txt</a>}, out)

    answers(0)
    mate = script('mate', "File.write(#{File.join(@tmp, 'mate.log').dump}, ARGV.join(\"\\n\"))")
    out, = run_command('Edit Conflicted File', env: { 'TM_MATE' => mate })
    assert_equal '', out
    assert_equal [ 'menu' ], dialog_calls.last.first(1)
    assert_equal File.join(@repo, 'a.txt'), File.read(File.join(@tmp, 'mate.log'))
  end

  def test_stash_show_and_pop
    write(File.join(@repo, 'a.txt'), "one\nstashed\n")
    answers('WIP: mine')
    out, = run_command('Stash')
    assert_match(/Saved working directory and index state On master: WIP: mine/, out)
    assert_equal "one\ntwo\n", File.read(File.join(@repo, 'a.txt'))

    out, = run_command('Show Stash') # a single stash is picked without asking
    assert_includes out, 'Diff for stash ‘ On master: WIP: mine’'
    assert_includes out, '<td class="code ins">stashed</td>'

    out, = run_command('Pop Stash')
    assert_includes out, "Popping stash ' On master: WIP: mine'"
    assert_equal "one\nstashed\n", File.read(File.join(@repo, 'a.txt'))

    git!(@repo, 'stash', '-q')
    answers(0)
    out, = run_command('Clear Stash')
    assert_equal "Stash cleared\n", out
    assert_equal '', git!(@repo, 'stash', 'list')
  end

  def setup_remote
    remote = File.join(@tmp, 'remote.git')
    git!(@tmp, 'clone', '-q', '--bare', @repo, remote)
    git!(@repo, 'remote', 'add', 'origin', remote)
    git!(@repo, 'fetch', '-q', 'origin')
    git!(@repo, 'branch', '-q', '--set-upstream-to=origin/master')
    remote
  end

  def push_from_elsewhere (remote, content)
    other = File.join(@tmp, 'other')
    git!(@tmp, 'clone', '-q', remote, other) unless File.directory?(other)
    git!(other, 'pull', '-q')
    write(File.join(other, 'a.txt'), content)
    commit_all(other, "Other: #{content.chomp}")
    git!(other, 'push', '-q', 'origin', 'master')
  end

  def test_push_and_outgoing
    remote = setup_remote
    write(File.join(@repo, 'a.txt'), "pushed\n")
    commit_all(@repo, 'To push')

    out, = run_command('Outgoing')
    assert_includes out, "<h2>'master' branch - <small> ahead</small></h2>"
    assert_includes out, 'To push'

    out, = run_command('Push')
    assert_includes out, "Pushing to remote source 'origin' for branch 'master'"
    assert_match(/<h2>Branch 'master': \h{7,}\.\.\h{7,}<\/h2>/, out)
    assert_includes out, 'To push'
    assert_equal git!(@repo, 'rev-parse', 'HEAD'), git!(remote, 'rev-parse', 'master')

    out, = run_command('Push')
    assert_includes out, 'Nothing to push.'
  end

  def test_fetch_and_pull
    remote = setup_remote
    push_from_elsewhere(remote, "fetched\n")
    out, = run_command('Fetch')
    assert_includes out, '<h2>Fetching from origin</h2>'
    assert_includes out, '<h2>Log of changes fetched</h2>'
    assert_includes out, 'Other: fetched'

    push_from_elsewhere(remote, "pulled\n")
    out, = run_command('Pull')
    assert_includes out, 'Pulling from remote source ‘origin’ on branch ‘master’'
    assert_includes out, '<h2>Log of changes pulled</h2>'
    assert_includes out, 'Other: pulled'
    assert_equal "pulled\n", File.read(File.join(@repo, 'a.txt'))
  end

  def test_revert
    write(File.join(@repo, 'a.txt'), "changed\n")
    answers(0) # “Revert”
    run_command('Revert', env: { 'TM_FILEPATH' => File.join(@repo, 'a.txt') })
    assert_equal "one\ntwo\n", File.read(File.join(@repo, 'a.txt'))
  end

  def test_create_tag
    answers('v1.0', 1) # tag name, then “No” to pushing it
    out, = run_command('Create Tag')
    assert_includes out, 'Tag v1.0 created'
    assert_equal "v1.0\n", git!(@repo, 'tag')
  end

  def test_compare_branches
    git!(@repo, 'checkout', '-q', '-b', 'other')
    write(File.join(@repo, 'b.txt'), "b\non other\n")
    commit_all(@repo, 'Other')
    answers({ 'returnArgument' => [ { 'name' => 'refs/heads/master' } ], 'currentBranch' => [ { 'name' => 'refs/heads/other' } ] })
    out, = run_command('Compare Branches')
    assert_includes out, 'Comparing branches refs/heads/master..refs/heads/other'
    assert_includes out, '<td class="code ins">on other</td>'
    assert_equal [ [ '-a', 'CompareBranches' ], [ '-w', 'token' ], [ '-x', 'token' ] ], dialog_calls
  end

  def test_config_and_submodules_pages
    out, = run_command('Config')
    assert_includes out, '<h1>Git Config</h1>'
    assert_includes out, "key: 'git-tmbundle.log.limit'"

    out, = run_command('Submodules')
    assert_includes out, 'Submodules on branch ‘master’'
    assert_includes out, 'No submodules defined.'
  end

  def test_init
    dir = File.join(@tmp, 'new project')
    FileUtils.mkdir_p(dir)
    out, = run_command('Git Init', env: { 'TM_PROJECT_DIRECTORY' => dir })
    assert_includes out, 'Initialized empty Git repository'
    assert File.directory?(File.join(dir, '.git'))
  end

  def test_fixup
    write(File.join(@repo, 'a.txt'), "x\n")
    commit_all(@repo, 'Use a, b | c $d')
    write(File.join(@repo, 'a.txt'), "y\n")
    commit_all(@repo, 'fixup! Use a')
    out, = run_command('Fixup!')
    assert_equal 'fixup! ${1|Use a\, b \| c \$d,First commit|}', out
  end

  # A copy of Bundle Support (symlinks) whose find_app finds a fake FileMerge
  # that logs its arguments.
  def support_with_fake_filemerge
    support = File.join(@tmp, 'support')
    FileUtils.mkdir_p(File.join(support, 'bin'))
    Dir.children(BundleSupportTest::SUPPORT).each { |name| File.symlink(File.join(BundleSupportTest::SUPPORT, name), File.join(support, name)) unless name == 'bin' }
    Dir.children(File.join(BundleSupportTest::SUPPORT, 'bin')).each { |name| File.symlink(File.join(BundleSupportTest::SUPPORT, 'bin', name), File.join(support, 'bin', name)) }
    app = File.join(@tmp, 'FileMerge.app')
    FileUtils.mkdir_p(File.join(app, 'Contents', 'MacOS'))
    File.write(File.join(support, 'bin', 'find_app'), "#!/bin/sh\nprintf '%s' '#{app}'\n")
    File.write(File.join(app, 'Contents', 'MacOS', 'FileMerge'), "#!/bin/sh\nprintf '%s\\n' \"$@\" > '#{@tmp}/filemerge.tmp' && mv '#{@tmp}/filemerge.tmp' '#{@tmp}/filemerge.log'\n")
    File.chmod(0755, File.join(support, 'bin', 'find_app'), File.join(app, 'Contents', 'MacOS', 'FileMerge'))
    support
  end

  def test_resolve_conflicts
    env = { 'TM_FILEPATH' => File.join(@repo, 'a.txt'), 'TM_SUPPORT_PATH' => support_with_fake_filemerge }
    out, = run_command('Git Resolve Conflicts', env: env, stdin: "one\ntwo\n")
    assert_equal "No conflicts to resolve in #{File.join(@repo, 'a.txt')}.\n", out

    out, = run_command('Git Resolve Conflicts', env: env, stdin: "one\n<<<<<<< HEAD\nmine\n=======\ntheirs\n>>>>>>> other\nlast\n")
    assert_equal '', out
    log = File.join(@tmp, 'filemerge.log')
    50.times { break if File.exist?(log); sleep 0.1 }
    args = File.read(log).split("\n")
    assert_equal [ '-left', '-right', '-merge' ], args.values_at(0, 2, 4)
    assert_equal File.join(@repo, 'a.txt'), args[5]
    assert_equal "one\nmine\nlast\n", File.read(args[1])
    assert_equal "one\ntheirs\nlast\n", File.read(args[3])
  end

  def test_dispatch_from_html_gateway
    # rb_gateway.js runs “tmruby dispatch.rb key=value …” from the HTML output
    assert_includes File.read(File.join(SUPPORT, 'resource', 'rb_gateway.js')), '"tmruby " + e_sh(TM_BUNDLE_SUPPORT) + "/dispatch.rb"'
    write(File.join(@repo, "b.txt"), "b\nb2\n")
    commit_all(@repo, "Second commit")
    env = {
      'PATH' => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}", 'TM_BUNDLED_RUBY' => RbConfig.ruby,
      'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT, 'TM_BUNDLE_SUPPORT' => SUPPORT, 'TM_PROJECT_DIRECTORY' => @repo, 'RUBYOPT' => '-W:deprecated',
    }
    rev = git!(@repo, 'rev-parse', '--short', 'HEAD').chomp
    out, err, status = Open3.capture3(env, 'tmruby', File.join(SUPPORT, 'dispatch.rb'), 'controller=diff', 'action=diff', "rev=#{rev}", "revision=#{rev}", 'path=.', "git_path=#{@repo}", 'layout=false', chdir: @repo)
    assert status.success?, err
    assert_empty err
    assert_includes out.force_encoding('UTF-8'), '<td class="code ins">b2</td>'

    out, err, status = Open3.capture3(env, 'tmruby', File.join(SUPPORT, 'dispatch.rb'), 'controller=config', 'action=set', 'scope=local', 'key=git-tmbundle.log.limit', 'value=7', chdir: @repo)
    assert status.success?, err
    assert_empty err
    assert_equal "7\n", git!(@repo, 'config', 'git-tmbundle.log.limit')
  end

  def test_commit_dialog_helper_revert
    write(File.join(@repo, 'a.txt'), "changed\n")
    env = {
      'PATH' => "#{BundleSupportTest::SUPPORT}/bin:#{ENV['PATH']}", 'TM_BUNDLED_RUBY' => RbConfig.ruby,
      'TM_SUPPORT_PATH' => BundleSupportTest::SUPPORT, 'TM_BUNDLE_SUPPORT' => SUPPORT, 'TM_PROJECT_DIRECTORY' => @repo, 'RUBYOPT' => '-W:deprecated',
    }
    out, err, status = Open3.capture3(env, File.join(SUPPORT, 'gateway', 'commit_dialog_helper.rb'), 'revert', 'a.txt', chdir: @repo)
    assert status.success?, err
    assert_empty err
    assert_equal "\0      a.txt\n", out
    assert_equal "one\ntwo\n", File.read(File.join(@repo, 'a.txt'))
  end
end
