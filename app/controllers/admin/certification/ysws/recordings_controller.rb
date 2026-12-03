# The project's full recordings gallery on the YSWS review page. It only loads
# when a reviewer opens it, since every recording also appears under its devlog.
class Admin::Certification::Ysws::RecordingsController < Admin::Certification::ApplicationController
  layout false

  def show
    @review = ::Certification::Ysws.find(params[:ysws_review_id])
    authorize @review, :show?
  end
end
