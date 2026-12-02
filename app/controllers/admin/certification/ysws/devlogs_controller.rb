# One devlog card on the YSWS review page, in its own Turbo Frame. Each response
# also carries the next devlog's frame, so a big review loads one devlog at a
# time instead of timing out. Read-only: it never claims the review.
class Admin::Certification::Ysws::DevlogsController < Admin::Certification::ApplicationController
  layout false

  def show
    @review = ::Certification::Ysws.find(params[:ysws_review_id])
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

    @commits = commits
    @lapses = recordings_in(@review.lapse_timelapses)
    @lookouts = recordings_in(@review.lookout_recordings)
  end

  private

  def commits
    ::Certification::CommitLoader.new(@review).commits_for(@devlog_review.post_devlog_id)
  rescue => e
    # A git host hiccup should cost this devlog its graph, not stop the devlogs
    # after it from loading.
    Rails.logger.error("CommitGraph load failed: #{e.message}")
    []
  end

  def recordings_in(recordings)
    window = @review.devlog_windows.slice(@devlog_review.post_devlog_id)
    ::Certification::DevlogRecordingBucketer
      .call(recordings: recordings, windows: window)
      .fetch(@devlog_review.post_devlog_id, [])
  end
end
