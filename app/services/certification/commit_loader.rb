module Certification
  # A YSWS review's commits, split up by the devlog they were made during.
  #
  # The review page loads one devlog per request, and a big project has
  # thousands of commits, so this keeps GitHub traffic down two ways:
  #
  # - The review's commit list is fetched once, cached for a few minutes, and
  #   each devlog picks its own commits out of it.
  # - A commit's line counts never change, so each commit is asked about once
  #   and its counts are cached for weeks.
  #
  # Cache reads and writes are batched, one round trip each, so a devlog with
  # hundreds of commits doesn't pay for hundreds of cache lookups. Entries hold
  # only what the review page shows, so they stay small.
  class CommitLoader
    LIST_TTL = 10.minutes
    STATS_TTL = 30.days
    # Concurrent requests for line counts, capped to avoid EMFILE (too many open
    # files) on large commit histories.
    STATS_BATCH_SIZE = 10

    def initialize(review)
      @review = review
      @provider = GitHost::Base.for(review.project.repo_url)
    end

    # The commits made during one devlog, with line counts.
    def commits_for(post_devlog_id)
      window = @review.devlog_windows[post_devlog_id]
      window ? with_stats(commits_in(window)) : []
    end

    # Every devlog's commits: { post_devlog_id => [commit, ...] }.
    def commits_by_devlog
      @review.devlog_windows.transform_values { |window| with_stats(commits_in(window)) }
    end

    private

    def commits_in(window)
      since  = Time.parse(window[:since])
      before = Time.parse(window[:before])
      commit_list.select { |commit| commit[:authored_at] && commit[:authored_at] >= since && commit[:authored_at] < before }
    end

    def commit_list
      @commit_list ||= Rails.cache.fetch([ "ysws_review_commits", @review.id ], expires_in: LIST_TTL) do
        fetch_commit_list
      end
    end

    # The submitter's commits across the whole review, without line counts.
    def fetch_commit_list
      windows = @review.devlog_windows.values
      return [] if @provider.nil? || windows.empty?

      since  = windows.map { |window| Time.parse(window[:since]) }.min
      before = windows.map { |window| Time.parse(window[:before]) }.max

      @provider.fetch_commits(since: since, before: before)
        .select { |commit| authored_by_submitter?(commit) }
        .map { |commit| commit.slice(:sha, :author_name, :authored_at, :url).merge(message: commit[:message]&.lines&.first&.strip) }
    end

    # The list response already carries the author, so other people's commits
    # are dropped before any line counts are fetched for them.
    def authored_by_submitter?(commit)
      username = @provider.owner
      email = @review.user.email
      return true if username.blank? && email.blank?

      (username.present? && commit[:author_login]&.casecmp?(username)) ||
        (email.present? && commit[:author_email]&.casecmp?(email))
    end

    def with_stats(commits)
      return commits if commits.empty?

      stats = cached_stats(commits)
      stats.merge!(fetch_and_cache_stats(commits.reject { |commit| stats.key?(commit[:sha]) }))

      commits.map { |commit| commit.merge(stats.fetch(commit[:sha], {})) }
    end

    # { sha => { additions:, deletions: } } for every commit already cached.
    def cached_stats(commits)
      Rails.cache.read_multi(*commits.map { |commit| stats_key(commit[:sha]) }).transform_keys(&:last)
    end

    # Asks the git host for the rest. A commit it can't answer for isn't cached,
    # so it's asked again next time.
    def fetch_and_cache_stats(commits)
      stats = commits.each_slice(STATS_BATCH_SIZE).flat_map { |batch|
        batch.map { |commit| Thread.new { @provider.fetch_commit(commit[:sha]) } }.map(&:value)
      }.compact.to_h { |commit| [ commit[:sha], commit.slice(:additions, :deletions) ] }

      Rails.cache.write_multi(stats.transform_keys { |sha| stats_key(sha) }, expires_in: STATS_TTL) if stats.any?
      stats
    end

    def stats_key(sha)
      [ "git_commit_stats", @review.project.repo_url, sha ]
    end
  end
end
