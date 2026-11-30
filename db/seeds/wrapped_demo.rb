# frozen_string_literal: true

# Development-only sample data that makes every Wrapped slide meaningful.
# Records are keyed on stable titles / slugs so db:seed stays idempotent.
if Rails.env.development?
  # Local dev has no Rails master key, so the Lockbox initializer has no key
  # either. Fall back to the sample key from example.env for the encrypted
  # columns this seed writes.
  Lockbox.master_key ||= ENV["LOCKBOX_MASTER_KEY"].presence ||
                         "7a5899bf15772d40bbba24d44886919ee83b2d62f59654552255890cb0065574"

  wrapped_user = User.find_by!(email: "kartikey@hackclub.com")
  sample_image = Rails.root.join("app/assets/images/free_sticker.avif")
  sample_attachment = Rails.root.join("app/assets/images/idea/question.png")

  attach_sample_image = lambda do |record|
    next if record.image.attached?

    record.image.attach(
      io: File.open(sample_image),
      filename: "free_sticker.avif",
      content_type: "image/avif"
    )
  end

  demo_address = {
    "name" => "Kartikey",
    "line1" => "1 Orbit Way",
    "city" => "San Francisco",
    "state" => "CA",
    "zip" => "94105",
    "country" => "US"
  }

  # The leaderboard needs a Hack Club identity and an opted-in preference.
  User::Identity.find_or_create_by!(user: wrapped_user, provider: "hack_club") do |identity|
    identity.uid = "dev-hack-club-#{wrapped_user.id}"
    identity.access_token = "dev-access-token"
  end
  preference = User::Preference.find_or_initialize_by(user: wrapped_user)
  preference.leaderboard_optin = true
  preference.save!

  community_user = User.find_or_create_by!(email: "wrapped-ada@example.com") do |user|
    user.display_name = "wrapped_ada"
    user.verification_status = :verified
  end

  project_specs = [
    {
      title: "Orbit Tracker",
      description: "A tiny app that shows where each planet is tonight.",
      shipped_at: 5.months.ago,
      marked_fire_at: 4.months.ago,
      devlogs: 8,
      devlog_seconds: 3_600,
      payout: 480,
      multiplier: 1.5,
      virality: 220
    },
    {
      title: "Nebula Notes",
      description: "Markdown notes that orbit around your ideas.",
      shipped_at: 4.months.ago,
      devlogs: 5,
      devlog_seconds: 2_700,
      payout: 260,
      multiplier: 1.0,
      virality: 0
    },
    {
      title: "Comet CLI",
      description: "A command-line comet chaser for your terminal.",
      shipped_at: 3.months.ago,
      devlogs: 4,
      devlog_seconds: 2_400,
      payout: 190,
      multiplier: 1.25,
      virality: 85
    },
    {
      title: "Lunar Lamp",
      description: "A desk lamp that fades with the moon phase.",
      shipped_at: 2.months.ago,
      marked_fire_at: 1.month.ago,
      devlogs: 3,
      devlog_seconds: 1_800,
      payout: 150,
      multiplier: 1.0,
      virality: 0
    },
    {
      title: "Stardance",
      description: "The Stardance program project.",
      devlogs: 2,
      devlog_seconds: 2_100
    },
    {
      title: "Solar Sketches",
      description: "A sketchbook that renders constellations from your doodles.",
      devlogs: 3,
      devlog_seconds: 2_100
    }
  ]

  ship_events = {}

  project_specs.each do |spec|
    slug = spec[:title].parameterize
    project = Project.find_or_create_by!(title: spec[:title]) do |record|
      record.description = spec[:description]
      record.ship_status = "draft"
      record.demo_url = "https://example.com/#{slug}"
      record.repo_url = "https://github.com/stardance-demo/#{slug}"
      record.project_type = "Web App"
      record.ai_declaration = "No AI was used to build this project."
    end
    Project::Membership.find_or_create_by!(project: project, user: wrapped_user) { |membership| membership.role = :owner }

    spec.fetch(:devlogs, 0).times do |index|
      body = "Devlog #{index + 1}: progress update for #{spec[:title]}."
      next if Post.of_devlogs(join: true).exists?(
        user_id: wrapped_user.id, project_id: project.id, post_devlogs: { body: body }
      )

      devlog = Post::Devlog.new(body: body, duration_seconds: spec[:devlog_seconds])
      devlog.attachments.attach(
        io: File.open(sample_attachment),
        filename: "devlog.png",
        content_type: "image/png"
      )
      devlog.save!
      created_at = (spec[:shipped_at] || 2.months.ago) - (spec[:devlogs] - index).days
      Post.create!(user: wrapped_user, project: project, postable: devlog, created_at: created_at)
    end

    next unless spec[:shipped_at]

    project.update_columns(
      shipped_at: spec[:shipped_at],
      ship_status: "approved",
      marked_fire_at: spec[:marked_fire_at]
    )

    event = Post.of_ship_events(join: true).find_by(project_id: project.id, user_id: wrapped_user.id)&.postable
    unless event
      event = Post::ShipEvent.new(
        body: "Shipped #{spec[:title]}!",
        certification_status: "approved",
        multiplier: spec[:multiplier],
        payout: spec[:payout],
        hours_at_ship: (spec[:devlogs] * spec[:devlog_seconds]).to_f / 1.hour
      )
      # Shipping normally requires identity verification, a banner, a review,
      # etc. Demo data skips those gates but still goes through the normal
      # callbacks so the post, vote balance and hours snapshot are consistent.
      event.save!(validate: false)
      Post.create!(user: wrapped_user, project: project, postable: event, created_at: spec[:shipped_at])
    end
    ship_events[spec[:title]] = event

    LedgerEntry.find_or_create_by!(
      user: wrapped_user,
      ledgerable: event,
      amount: spec[:payout],
      reason: "Ship payout: #{spec[:title]}"
    ) do |entry|
      entry.created_by = "wrapped-demo"
      entry.created_at = spec[:shipped_at] + 1.day
    end

    next unless spec[:virality].positive?

    LedgerEntry.find_or_create_by!(
      user: wrapped_user,
      ledgerable: project,
      amount: spec[:virality],
      reason: "Virality bonus: #{spec[:title]}"
    ) do |entry|
      entry.created_by = "wrapped-demo"
      entry.created_at = spec[:shipped_at] + 2.days
    end
  end

  # A manual grant gives the "Manual grants & adjustments" category a value
  # and a clearly identifiable biggest single earning.
  LedgerEntry.find_or_create_by!(
    user: wrapped_user,
    ledgerable: wrapped_user,
    amount: 600,
    reason: "Welcome to Stardance grant"
  ) { |entry| entry.created_by = "wrapped-demo" }

  [
    [ "super_star", 4.months.ago ],
    [ "viral_good", 3.months.ago ],
    [ "certificate_earned", 1.month.ago ]
  ].each do |slug, earned_at|
    achievement = User::Achievement.find_or_create_by!(
      user: wrapped_user,
      achievement_slug: slug
    ) do |record|
      record.earned_at = earned_at
      record.notified = true
    end

    LedgerEntry.find_or_create_by!(
      user: wrapped_user,
      ledgerable: achievement,
      amount: 75,
      reason: "Achievement reward: #{slug}"
    ) do |entry|
      entry.created_by = "wrapped-demo"
      entry.created_at = earned_at
    end
  end

  paid_item = ShopItem::SillyItemType.find_or_create_by!(name: "Wrapped Hoodie") do |item|
    item.description = "A cosy hoodie for the cosmos."
    item.ticket_cost = 420
    item.enabled = true
    item.enabled_xx = true
    attach_sample_image.call(item)
  end

  [
    { price: 420, quantity: 1, state: "fulfilled", ordered_at: 3.months.ago },
    { price: 420, quantity: 1, state: "fulfilled", ordered_at: 2.months.ago },
    { price: 420, quantity: 2, state: "pending", ordered_at: 1.month.ago }
  ].each_with_index do |spec, index|
    order = ShopOrder.find_or_create_by!(
      user: wrapped_user,
      shop_item: paid_item,
      external_ref: "wrapped-demo-order-#{index + 1}"
    ) do |record|
      record.frozen_item_price = spec[:price]
      record.quantity = spec[:quantity]
      record.frozen_address = demo_address
      record.region = "US"
      record.created_at = spec[:ordered_at]
    end
    order.update_column(:aasm_state, spec[:state]) unless order.aasm_state == spec[:state]
  end

  # Sticky streak days pay out a free sticker each. One free item and one
  # order per claimed day keeps the claim's uniqueness constraints happy.
  sticker_item = ShopItem::SillyItemType.find_or_create_by!(name: "Wrapped Sticker") do |item|
    item.description = "A collectible sticker from your Sticky Streak."
    item.ticket_cost = 0
    item.enabled = true
    item.enabled_xx = true
    attach_sample_image.call(item)
  end

  sticky_run = StickyStreak.find_or_create_by!(user: wrapped_user, kind: :first) do |run|
    run.started_on = Date.new(2026, 6, 1)
  end

  8.times do |index|
    day = index + 1
    next if StickyStreakClaim.exists?(sticky_streak: sticky_run, day_number: day)

    order = ShopOrder.create!(
      user: wrapped_user,
      shop_item: sticker_item,
      frozen_item_price: 0,
      quantity: 1,
      frozen_address: demo_address,
      region: "US",
      created_at: sticky_run.started_on + index.days
    )
    StickyStreakClaim.create!(sticky_streak: sticky_run, day_number: day, shop_order: order)
  end

  # Daily activity for the June–October streak calendar. A skipped day every
  # week keeps the graph from looking like a solid block.
  (Date.new(2026, 6, 1)..Date.new(2026, 10, 31)).each do |date|
    next if date.day % 9 == 0

    seconds = 300 + ((date.to_time.to_i / 86_400) % 12) * 900
    StreakActivity.find_or_create_by!(user: wrapped_user, activity_date: date) do |activity|
      activity.coded_seconds = seconds
    end
  end
  wrapped_user.recalculate_streak!

  # A shipped project belonging to someone else gives the demo user something
  # to rate and report (the app forbids voting on your own projects).
  community_project = Project.find_or_create_by!(title: "Community Beacon") do |project|
    project.description = "A welcome beacon for new Stardance builders."
    project.ship_status = "approved"
    project.shipped_at = 2.months.ago
    project.project_type = "Web App"
    project.ai_declaration = "No AI was used to build this project."
  end
  Project::Membership.find_or_create_by!(project: community_project, user: community_user) do |membership|
    membership.role = :owner
  end

  # One rating per ship event, so fourteen ratings need fourteen ships.
  14.times do |index|
    event = Post.of_ship_events(join: true)
                .find_by(project_id: community_project.id, user_id: community_user.id,
                         post_ship_events: { body: "Community Beacon ship ##{index + 1}" })&.postable
    unless event
      event = Post::ShipEvent.new(
        body: "Community Beacon ship ##{index + 1}",
        certification_status: "approved",
        multiplier: 1.0,
        payout: 200
      )
      event.save!(validate: false)
      Post.create!(user: community_user, project: community_project, postable: event, created_at: (14 - index).weeks.ago)
    end

    Vote.find_or_create_by!(user: wrapped_user, ship_event: event, project: community_project) do |vote|
      vote.reason = "This is a genuinely thoughtful project with clear documentation and a very polished demo, great work."
      vote.originality_score = 6 + (index % 4)
      vote.technical_score = 7 + (index % 3)
      vote.usability_score = 6 + (index % 4)
      vote.storytelling_score = 7 + (index % 3)
      vote.demo_opened = true
      vote.repo_opened = true
    end
  end

  User::VoteVerdict.find_or_create_by!(user: wrapped_user) do |verdict|
    verdict.verdict = "blessed"
    verdict.quality_score = 8.4
    verdict.assessed_at = 1.month.ago
  end

  Project::Report.find_or_create_by!(reporter: wrapped_user, project: community_project) do |report|
    report.reason = "other"
    report.details = "The demo link could use an update so reviewers can see the latest version."
  end

  slack_mission = Mission.find_by!(slug: "slack-bot")
  submission = Mission::Submission.find_or_create_by!(
    ship_event: ship_events.fetch("Orbit Tracker"),
    mission: slack_mission
  ) { |record| record.payout_path = "voting" }
  submission.update_columns(
    status: "approved",
    reviewed_at: 4.months.ago,
    reviewed_by_id: wrapped_user.id
  ) unless submission.approved?
end
