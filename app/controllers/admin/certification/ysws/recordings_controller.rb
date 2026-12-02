# The project's full recordings gallery on the YSWS review page. It only loads
# when a reviewer opens it: the same recordings already appear under each
# devlog, and a big project has hundreds of hours of them.
class Admin::Certification::Ysws::RecordingsController < Admin::Certification::ApplicationController
  layout false

  def show
    @review = ::Certification::Ysws.includes(:project).find(params[:ysws_review_id])
    authorize @review, :show?

    @lapse_timelapses = @review.lapse_timelapses
    @lookout_recordings = @review.lookout_recordings
    @lapse_owner_uid = @review.owner_hackatime_uid
  end
end
