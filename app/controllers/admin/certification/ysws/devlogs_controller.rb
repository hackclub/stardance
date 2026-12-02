# One devlog card on the YSWS review page, rendered into its own Turbo Frame.
#
# A big project has too many devlogs, commits and recordings to build in one
# request, so the review page asks for its devlogs one at a time: each response
# carries the frame for the next devlog, which loads once this one lands. Only
# this devlog's commits and recordings are fetched.
#
# Read-only. It never claims the review, so loading it twice is harmless.
class Admin::Certification::Ysws::DevlogsController < Admin::Certification::ApplicationController
  layout false

  def show
    @review = ::Certification::Ysws.includes(:project, :user, :mac_analysis).find(params[:ysws_review_id])
    authorize @review, :show?

    # Any devlog of this project's reviews: earlier reviews' devlogs are shown
    # too, frozen, above this review's own.
    @devlog_review = ::Certification::Devlog
      .joins(:ysws_review)
      .where(certification_ysws_reviews: { project_id: @review.project_id })
      .includes(post_devlog: [ :post, :attachments_attachments ])
      .find(params[:id])

    @repo_info = helpers.parse_repo_info(@review.project.repo_url)
    @lapse_owner_uid = @review.owner_hackatime_uid

    window = @review.devlog_windows.slice(@devlog_review.post_devlog_id)
    @commits = commits_in(window)
    @lapses = recordings_in(window, @review.lapse_timelapses)
    @lookouts = recordings_in(window, @review.lookout_recordings)
  end

  private

  def commits_in(window)
    ::Certification::CommitLoader.call(
      windows: window,
      project: @review.project,
      github_username: @repo_info&.dig(:username),
      email: @review.user.email
    ).fetch(@devlog_review.post_devlog_id, [])
  rescue => e
    # A git host hiccup should cost this devlog its graph, not stop the devlogs
    # after it from loading.
    Rails.logger.error("CommitGraph load failed: #{e.message}")
    []
  end

  def recordings_in(window, recordings)
    ::Certification::DevlogRecordingBucketer
      .call(recordings: recordings, windows: window)
      .fetch(@devlog_review.post_devlog_id, [])
  end
end
