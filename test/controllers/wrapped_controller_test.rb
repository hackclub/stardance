require "test_helper"

class WrappedControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user(slack_id: "U_WRAPPED_PAGE", display_name: "wrapped_page")
    sign_in(@user)
  end

  test "index renders the signed-in user's recap" do
    @user.ledger_entries.create!(amount: 42, reason: "Test grant", ledgerable: @user)

    get wrapped_path

    assert_response :success
    assert_select "h1.wrapped-page__title", text: /Your Stardance/
    assert_select ".wrapped-page__breakdown-amount", text: "+42"
    assert_select ".wrapped-page__bento-cell", minimum: 10
    assert_select "a.sidebar__nav-link[href=?]", wrapped_path
    assert_select ".wrapped-page[data-controller=?]", "wrapped-slides"
    assert_select ".wrapped-page__slide", 13
    assert_select ".wrapped-page__slide:not([hidden])", 1
    assert_select "#wrapped-earned"
    assert_select "#wrapped-spent"
    assert_select "#wrapped-devlogs"
    assert_select "#wrapped-streaks"
    assert_select "#wrapped-leaderboard", count: 0
    assert_select "#wrapped-votes"
    assert_select "[data-wrapped-slides-target=?]", "previous"
    assert_select "[data-wrapped-slides-target=?]", "next"
    assert_select ".wrapped-page__dot", 13
    assert_select "[data-wrapped-slides-target=?]", "bento"
    assert_select "button", text: "Download bento"
    assert_select ".wrapped-page__bento-label", text: "Longest streak"
    assert_select "[data-wrapped-bento-activity=true]"
    assert_select ".wrapped-page__bento-cell--activity .wrapped-page__activity-day", minimum: 100
    assert_select ".wrapped-page__bento-cell--activity .wrapped-page__activity-day--level-0", minimum: 1
    assert_select ".wrapped-page__bento-label", text: "Current balance", count: 0
    assert_select ".wrapped-page__bento-label", text: "Reports filed", count: 0
  end

  test "index does not show another user's stardust" do
    other = create_user(slack_id: "U_WRAPPED_OTHER", display_name: "wrapped_other")
    other.ledger_entries.create!(amount: 99, reason: "Someone else's grant", ledgerable: other)

    get wrapped_path

    assert_response :success
    assert_select ".wrapped-page__breakdown-amount", text: "+99", count: 0
  end

  test "index requires a signed-in user" do
    reset!

    get wrapped_path

    assert_response :redirect
  end

  test "index shows best ship and virality slides when present" do
    project = Project.create!(title: "Virality Ship", description: "A viral project", ship_status: "approved", shipped_at: Time.current, duration_seconds: 3600)
    Project::Membership.create!(project: project, user: @user, role: :owner)
    ship_event = Post::ShipEvent.create!(body: "Ship", uploading_attachments: true, multiplier: 2.0)
    project.posts.create!(user: @user, postable: ship_event)
    @user.ledger_entries.create!(amount: 100, reason: "Ship payout", ledgerable: ship_event)
    @user.ledger_entries.create!(amount: 50, reason: "Virality bonus", ledgerable: project)

    get wrapped_path

    assert_response :success
    assert_select "#wrapped-best-ship", text: /Your best ship/
    assert_select "#wrapped-virality", text: /Virality wins/
    assert_select "#wrapped-efficiency", text: /Your most efficient ship/
    assert_select ".wrapped-page__slide", 16
  end
end
