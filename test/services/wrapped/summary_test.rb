require "test_helper"

class Wrapped::SummaryTest < ActiveSupport::TestCase
  PIXEL = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII=".freeze

  setup do
    @user = create_user(slack_id: "U_WRAPPED", display_name: "wrapped_builder")
  end

  test "summarizes earned and spent stardust by category and finds the biggest haul" do
    attendance = ShowAndTellAttendance.create!(user: @user, date: Date.current)
    @user.ledger_entries.create!(amount: 400, reason: "Ship event payout: Nebula", ledgerable: @user)
    @user.ledger_entries.create!(amount: 75, reason: "Show and tell payout", ledgerable: attendance)
    @user.ledger_entries.create!(amount: -60, reason: "Shop order", ledgerable: @user)

    summary = Wrapped::Summary.new(@user)

    assert_equal 475, summary.total_earned
    assert_equal 60, summary.total_spent
    assert_equal 415, summary.balance
    assert_equal [ "manual", "show_and_tell" ], summary.categories.map { |category| category[:key] }
    assert_equal 400, summary.biggest_haul[:amount]
    assert_equal "Manual grants & adjustments", summary.biggest_haul[:source]
  end

  test "matches ship payouts back to their projects and picks the best ship" do
    project = Project.create!(title: "Nebula")
    Project::Membership.create!(project: project, user: @user, role: :owner)
    ship_event = Post::ShipEvent.create!(body: "Shipped!", uploading_attachments: true, multiplier: 2.5)
    project.posts.create!(user: @user, postable: ship_event)
    project.update!(shipped_at: Time.current, duration_seconds: 2.hours.to_i, marked_fire_at: Time.current)
    @user.ledger_entries.create!(amount: 300, reason: "Ship event payout: Nebula", ledgerable: ship_event)

    summary = Wrapped::Summary.new(@user)

    assert_equal 1, summary.shipped_projects.size
    assert_equal 2.0, summary.shipped_projects.first[:hours]
    assert_equal 300, summary.shipped_projects.first[:stardust]
    assert_equal 0, summary.shipped_projects.first[:virality]
    assert_equal 300, summary.shipped_projects.first[:total_stardust]
    assert_equal 2.5, summary.shipped_projects.first[:multiplier]
    assert_equal 2.0, summary.total_hours
    assert_equal project.id, summary.best_project[:id]
    assert_equal 150.0, summary.efficiency_project[:stardust_per_hour]
    assert_equal [ project.title ], summary.superstars.map { |star| star[:title] }
  end

  test "lists counted orders with their cost and status" do
    @user.ledger_entries.create!(amount: 100, reason: "Test grant", ledgerable: @user)
    @user.update!(has_gotten_free_stickers: true)
    item = ShopItem.new(name: "Test sticker", description: "A test item", ticket_cost: 0,
                        type: "ShopItem::ThirdPartyPhysical", enabled: true)
    item.image.attach(io: StringIO.new(Base64.decode64(PIXEL)), filename: "px.png", content_type: "image/png")
    item.save!
    order_attributes = {
      user: @user,
      shop_item: item,
      quantity: 2,
      frozen_item_price: 10,
      frozen_modifiers_price: 5,
      frozen_address: { "country" => "US" }
    }
    fraud_project = Project.create!(title: "Fraud review")
    ShopOrder.create!(**order_attributes, aasm_state: "pending")
    rejected_order = ShopOrder.create!(**order_attributes, aasm_state: "rejected",
                                       internal_rejection_reason: "Test rejection", fraud_related_project: fraud_project)
    refunded_order = ShopOrder.create!(**order_attributes, aasm_state: "refunded")
    # Both uncounted orders were refunded, so their charges net out in the ledger.
    LedgerEntry.where(ledgerable: [ rejected_order, refunded_order ]).delete_all

    summary = Wrapped::Summary.new(@user)

    assert_equal 1, summary.orders_count
    assert_equal 25, summary.orders_spent
    assert_equal "Pending", summary.orders.first[:status]
    assert_equal 25, summary.orders.first[:amount]
    assert_equal 25, summary.biggest_purchase[:amount]
  end

  test "counts devlogs per project and finds the project with the most time" do
    first = Project.create!(title: "First")
    second = Project.create!(title: "Second")
    Project::Membership.create!(project: first, user: @user, role: :owner)
    Project::Membership.create!(project: second, user: @user, role: :owner)

    [ 1.hour, 2.hours ].each do |duration|
      devlog = Post::Devlog.create!(body: "Progress", duration_seconds: duration.to_i, uploading_attachments: true)
      first.posts.create!(user: @user, postable: devlog)
    end
    devlog = Post::Devlog.create!(body: "More progress", duration_seconds: 4.hours.to_i, uploading_attachments: true)
    second.posts.create!(user: @user, postable: devlog)

    summary = Wrapped::Summary.new(@user)

    assert_equal 3, summary.total_devlogs
    assert_equal 7.0, summary.total_devlog_hours
    assert_equal [ [ "First", 2 ], [ "Second", 1 ] ], summary.devlog_projects.map { |project| [ project[:title], project[:count] ] }
    assert_equal "Second", summary.most_time_project[:title]
  end

  test "summarizes sticky streaks and builds the daily activity graph" do
    start_date = StreakActivity::CALENDAR_FIRST_MONTH
    StickyStreak.create!(user: @user, kind: "first", started_on: start_date)
    [ 300, 3600, 120 ].each_with_index do |seconds, index|
      StreakActivity.create!(user: @user, activity_date: start_date + index.days, coded_seconds: seconds)
    end
    @user.update!(current_streak: 2)

    summary = Wrapped::Summary.new(@user)
    graph = summary.activity_graph

    assert_equal 2, summary.streak[:current]
    assert_equal 2, summary.streak[:longest]
    assert_equal 1, summary.streak[:sticky_runs]
    assert_equal 2, summary.streak[:sticky_days]
    assert_equal 0, summary.streak[:claimed_stickers]
    assert_equal 3, graph[:active_days]
    assert_equal 4020, graph[:total_seconds]
    assert_equal 2, graph[:days].find { |day| day[:date] == start_date }[:level]
    assert_equal 1, graph[:days].find { |day| day[:date] == start_date + 2.days }[:level]
    assert graph[:days].find { |day| day[:date] == start_date }[:sticky]
  end

  test "shows all-time leaderboard rank and the top three" do
    leaders = [ @user,
                create_user(slack_id: "U_LEADER_1", display_name: "leader_one"),
                create_user(slack_id: "U_LEADER_2", display_name: "leader_two") ]
    leaders.zip([ 100, 300, 200 ]).each do |leader, earned|
      leader.update!(approx_total_earned: earned)
      preference = leader.preference || leader.build_preference
      preference.update!(leaderboard_optin: true)
    end

    summary = Wrapped::Summary.new(@user)

    assert_equal 3, summary.leaderboard[:rank]
    assert_equal 3, summary.leaderboard[:total]
    assert_equal %w[leader_one leader_two wrapped_builder], summary.leaderboard[:top_users].map { |leader| leader[:name] }
  end

  test "counts community activity for the user" do
    @user.award_achievement!(:certificate_earned)
    User::VoteVerdict.create!(user: @user, verdict: "blessed")
    Project::Report.create!(reporter: @user, project: projects(:two), reason: "other", details: "A sufficiently detailed report")

    mission = create_mission
    project = Project.create!(title: "Mission ship")
    Project::Membership.create!(project: project, user: @user, role: :owner)
    ship_to_mission!(project, @user, mission, status: "approved")

    summary = Wrapped::Summary.new(@user)

    assert_equal [ "Certified Stardancer" ], summary.achievements.map { |achievement| achievement[:name] }
    assert_equal "blessed", summary.verdict
    assert_equal 1, summary.reports_count
    assert_equal [ mission.name ], summary.missions
  end

  test "caches the whole payload while keeping project collections fresh" do
    @user.ledger_entries.create!(amount: 42, reason: "Cached grant", ledgerable: @user)
    cache = ActiveSupport::Cache::MemoryStore.new

    Rails.stub(:cache, cache) do
      assert_equal 42, Wrapped::Summary.new(@user).total_earned

      @user.ledger_entries.create!(amount: 8, reason: "Later grant", ledgerable: @user)
      @user.streak_activities.create!(activity_date: Date.current, coded_seconds: 300)
      project = Project.create!(title: "Fresh Ship", ship_status: "approved", shipped_at: Time.current)
      Project::Membership.create!(project: project, user: @user, role: :owner)

      summary = Wrapped::Summary.new(@user)
      assert_equal 42, summary.total_earned
      assert_equal 0, summary.orders_count
      assert_equal 0, summary.activity_graph[:active_days]
      assert_includes summary.shipped_projects.map { |item| item[:title] }, "Fresh Ship"

      cache.clear
      cleared = Wrapped::Summary.new(@user)
      assert_equal 50, cleared.total_earned
      assert_equal 1, cleared.activity_graph[:active_days]
    end
  end

  test "resolves mission achievements" do
    mission = create_mission
    mission.update!(achievement_name: "Stargazer")
    @user.achievements.create!(achievement_slug: mission.achievement_slug, earned_at: Time.current)

    summary = Wrapped::Summary.new(@user)

    assert_equal [ "Stargazer" ], summary.achievements.map { |achievement| achievement[:name] }
  end

  test "includes virality in best shipped and lists virality projects" do
    ship_project = Project.create!(title: "Ship Only", ship_status: "approved", shipped_at: Time.current, duration_seconds: 3600)
    viral_project = Project.create!(title: "Viral Ship", ship_status: "approved", shipped_at: Time.current, duration_seconds: 3600)
    Project::Membership.create!(project: ship_project, user: @user, role: :owner)
    Project::Membership.create!(project: viral_project, user: @user, role: :owner)

    ship_event = Post::ShipEvent.create!(body: "Ship", uploading_attachments: true)
    ship_project.posts.create!(user: @user, postable: ship_event)
    @user.ledger_entries.create!(amount: 200, reason: "Ship payout", ledgerable: ship_event)

    viral_event = Post::ShipEvent.create!(body: "Viral", uploading_attachments: true)
    viral_project.posts.create!(user: @user, postable: viral_event)
    @user.ledger_entries.create!(amount: 100, reason: "Ship payout", ledgerable: viral_event)
    @user.ledger_entries.create!(amount: 150, reason: "Virality bonus", ledgerable: viral_project)

    summary = Wrapped::Summary.new(@user)

    assert_equal viral_project.id, summary.best_project[:id]
    assert_equal 250, summary.best_project[:total_stardust]
    assert_equal [ [ "Viral Ship", 150 ] ], summary.virality_projects.map { |project| [ project[:title], project[:virality] ] }
  end
end
