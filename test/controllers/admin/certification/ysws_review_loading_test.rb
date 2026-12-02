require "test_helper"

# A huge project used to time out the review page, because every devlog,
# commit and recording was built in one request. The page now loads each
# devlog in its own Turbo Frame, one after another, and the recordings gallery
# only when a reviewer opens it.
class Admin::Certification::YswsReviewLoadingTest < ActionDispatch::IntegrationTest
  include UserFactory
  include ActionView::RecordIdentifier

  setup do
    @admin = create_user(slack_id: "U_YSWS_LOAD_ADMIN", display_name: "ysws_load_admin")
    @admin.grant_role!(:admin)
    @shipper = create_user(slack_id: "U_YSWS_LOAD_SHIPPER", display_name: "ysws_load_shipper")
    @project = Project.create!(title: "Huge project")
    Project::Membership.create!(project: @project, user: @shipper, role: :owner)
  end

  test "the review page renders only the first devlog, as a frame that loads itself" do
    review = review_with_devlogs(3)
    first = review.devlog_reviews.order(:id).first

    sign_in @admin
    Certification::YswsAirtable.stub(:record_for, nil) do
      get admin_certification_ysws_review_path(review)
    end

    assert_response :success
    assert_select "turbo-frame.devlog-review-group__frame", count: 1
    assert_select "turbo-frame##{dom_id(first)}[data-turbo=false][src=?]",
                  admin_certification_ysws_review_devlog_path(review, first)
    assert_select ".devlog-item", count: 0
  end

  test "the recordings gallery waits behind a closed toggle" do
    review = review_with_devlogs(1)

    sign_in @admin
    Certification::YswsAirtable.stub(:record_for, nil) do
      get admin_certification_ysws_review_path(review)
    end

    assert_select "details:not([open]) turbo-frame#ysws_review_recordings[loading=lazy][src=?]",
                  admin_certification_ysws_review_recordings_path(review)
    assert_select ".recording-gallery", count: 0
  end

  test "a devlog renders its card and the frame for the next devlog" do
    review = review_with_devlogs(2)
    first, second = review.devlog_reviews.order(:id).to_a

    sign_in @admin
    get admin_certification_ysws_review_devlog_path(review, first)

    assert_response :success
    assert_select "turbo-frame##{dom_id(first)} #devlog-review-#{first.id}:not(.devlog-item--frozen)"
    assert_select "turbo-frame##{dom_id(first)} turbo-frame##{dom_id(second)}[src=?]",
                  admin_certification_ysws_review_devlog_path(review, second)
  end

  test "the last devlog ends the chain" do
    review = review_with_devlogs(2)
    last = review.devlog_reviews.order(:id).last

    sign_in @admin
    get admin_certification_ysws_review_devlog_path(review, last)

    assert_response :success
    assert_select "#devlog-review-#{last.id}"
    assert_select "turbo-frame[src]", count: 0
  end

  test "an earlier review's devlog renders read-only" do
    prior_review = review_with_devlogs(1)
    review = review_with_devlogs(1)

    sign_in @admin
    get admin_certification_ysws_review_devlog_path(review, prior_review.devlog_reviews.first)

    assert_response :success
    assert_select ".devlog-item--frozen"
    assert_select "button.btn-approve[disabled]"
  end

  test "a devlog from another project is not found" do
    review = review_with_devlogs(1)
    other_project = Project.create!(title: "Someone else's project")
    Project::Membership.create!(project: other_project, user: @shipper, role: :owner)
    other_review = review_with_devlogs(1, project: other_project)

    sign_in @admin
    get admin_certification_ysws_review_devlog_path(review, other_review.devlog_reviews.first)

    assert_response :not_found
  end

  test "people who can't review are refused a devlog" do
    review = review_with_devlogs(1)

    sign_in @shipper
    get admin_certification_ysws_review_devlog_path(review, review.devlog_reviews.first)

    assert_response :forbidden
  end

  test "the recordings gallery renders inside its frame" do
    review = review_with_devlogs(1)

    sign_in @admin
    get admin_certification_ysws_review_recordings_path(review)

    assert_response :success
    assert_select "turbo-frame#ysws_review_recordings .recording-gallery"
  end

  private

  def review_with_devlogs(count, project: @project)
    ship_event = Post::ShipEvent.create!(body: "Ship it", uploading_attachments: true)
    Post.create!(project: project, user: @shipper, postable: ship_event)
    review = Certification::Ysws.create!(user: @shipper, project: project, post_ship_event: ship_event, original_minutes: 60 * count)

    count.times do |i|
      devlog = Post::Devlog.new(body: "Worked on part #{i + 1}", duration_seconds: 1.hour)
      devlog.uploading_attachments = true
      devlog.save!
      Post.create!(project: project, user: @shipper, postable: devlog)
      Certification::Devlog.create!(post_devlog: devlog, ysws_review: review, original_minutes: 60)
    end

    review
  end
end
