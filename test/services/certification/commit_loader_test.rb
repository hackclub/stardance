require "test_helper"

# The YSWS review page loads one devlog per request, so CommitLoader has to keep
# a big project from turning into thousands of GitHub calls.
class Certification::CommitLoaderTest < ActiveSupport::TestCase
  include UserFactory

  # Stands in for GitHost::Github and counts what it's asked for.
  class FakeGitHost
    attr_reader :owner, :list_calls, :stat_calls

    def initialize(commits:, stats:)
      @owner = "maker"
      @commits = commits
      @stats = stats
      @list_calls = 0
      @stat_calls = []
      @lock = Mutex.new
    end

    def fetch_commits(since:, before:)
      @list_calls += 1
      @commits
    end

    def fetch_commit(sha)
      @lock.synchronize { @stat_calls << sha }
      @stats[sha]&.merge(sha: sha)
    end
  end

  setup do
    @maker = create_user(slack_id: "U_COMMIT_LOADER_MAKER", display_name: "commit_loader_maker")
    project = Project.create!(title: "Dragon launcher", repo_url: "https://github.com/maker/dragon-launcher")
    Project::Membership.create!(project: project, user: @maker, role: :owner)

    @first_devlog = create_devlog(project, at: 3.days.ago)
    @second_devlog = create_devlog(project, at: 2.days.ago)

    ship_event = Post::ShipEvent.create!(body: "Ship it", uploading_attachments: true)
    Post.create!(project: project, user: @maker, postable: ship_event)
    @review = Certification::Ysws.create!(user: @maker, project: project, post_ship_event: ship_event, original_minutes: 120)

    @host = FakeGitHost.new(
      commits: [
        commit("aaa", at: 4.days.ago),
        commit("bbb", at: 30.hours.ago),
        commit("ccc", at: 30.hours.ago, login: "someone-else", email: "someone@example.test")
      ],
      stats: { "aaa" => { additions: 10, deletions: 2 }, "bbb" => { additions: 5, deletions: 1 } }
    )
  end

  test "each devlog gets the submitter's commits from its own window, with line counts" do
    commits = load_commits(@second_devlog)

    assert_equal [ "bbb" ], commits.map { |c| c[:sha] }
    assert_equal 5, commits.first[:additions]
    assert_equal 1, commits.first[:deletions]
  end

  test "the commit list is fetched once, however many devlogs ask" do
    load_commits(@first_devlog)
    load_commits(@second_devlog)

    assert_equal 1, @host.list_calls
  end

  test "a commit's line counts are fetched once, then come from the cache" do
    load_commits(@second_devlog)
    load_commits(@second_devlog)

    assert_equal [ "bbb" ], @host.stat_calls
  end

  test "a commit the host can't count isn't cached, so it's asked again" do
    @host = FakeGitHost.new(commits: [ commit("ddd", at: 30.hours.ago) ], stats: {})

    load_commits(@second_devlog)
    commits = load_commits(@second_devlog)

    assert_equal [ "ddd", "ddd" ], @host.stat_calls
    assert_nil commits.first[:additions]
  end

  private

  # Each call is a fresh loader, like each devlog's request, sharing one cache.
  def load_commits(devlog)
    @cache ||= ActiveSupport::Cache::MemoryStore.new
    Rails.stub(:cache, @cache) do
      GitHost::Base.stub(:for, @host) do
        Certification::CommitLoader.new(@review).commits_for(devlog.id)
      end
    end
  end

  def create_devlog(project, at:)
    devlog = Post::Devlog.new(body: "Worked on the launcher", duration_seconds: 1.hour)
    devlog.uploading_attachments = true
    devlog.save!
    Post.create!(project: project, user: @maker, postable: devlog, created_at: at)
    devlog
  end

  def commit(sha, at:, login: "maker", email: @maker.email)
    { sha: sha, message: "Commit #{sha}\n\nDetails", author_name: login, author_login: login,
      author_email: email, authored_at: at, url: "https://github.com/maker/dragon-launcher/commit/#{sha}" }
  end
end
