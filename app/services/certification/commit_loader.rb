module Certification
  # Fetches a project's commits for the given devlog windows and buckets them by
  # devlog, with each commit's additions and deletions filled in.
  #
  # windows: { post_devlog_id => { since: iso8601, before: iso8601 } }, as built
  #          by Certification::Ysws#devlog_windows.
  # Returns: { post_devlog_id => [commit_hash, ...] }, or {} when the repo isn't
  #          on a supported host or has no matching commits.
  class CommitLoader
    def self.call(windows:, project:, github_username: nil, email: nil)
      new(windows, project, github_username, email).call
    end

    def initialize(windows, project, github_username, email)
      @windows = windows
      @project = project
      @github_username = github_username
      @email = email
    end

    def call
      return {} if @windows.empty?

      provider = GitHost::Base.for(@project.repo_url)
      return {} unless provider

      all_since  = @windows.values.map { |w| Time.parse(w[:since]) }.min
      all_before = @windows.values.map { |w| Time.parse(w[:before]) }.max

      all_commits = provider.fetch_commits(since: all_since, before: all_before)
      return {} if all_commits.empty?

      # Filter by author before fetching stats — list response already has author_login
      # and author_email, so we avoid stat API calls for commits we'd discard anyway.
      if @github_username.present? || @email.present?
        all_commits = all_commits.select do |c|
          (@github_username.present? && c[:author_login]&.downcase == @github_username.downcase) ||
            (@email.present? && c[:author_email]&.downcase == @email.downcase)
        end
      end

      return {} if all_commits.empty?

      # Fetch per-commit stats in parallel, capped at 10 concurrent connections
      # to avoid EMFILE (too many open files) on large commit histories.
      all_commits_with_stats = all_commits.each_slice(10).flat_map do |batch|
        batch.map { |c| Thread.new { provider.fetch_commit(c[:sha]) || c } }.map(&:value)
      end

      @windows.transform_values do |window|
        since_t  = Time.parse(window[:since])
        before_t = Time.parse(window[:before])
        all_commits_with_stats.select { |c| c[:authored_at] && c[:authored_at] >= since_t && c[:authored_at] < before_t }
      end
    end
  end
end
