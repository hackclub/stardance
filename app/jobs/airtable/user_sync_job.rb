class Airtable::UserSyncJob < Airtable::BaseSyncJob
  def table_name = "_users"

  # Only sync users with emails to avoid duplicate nil key issues in Airtable
  def records = User.where.not(email: [ nil, "" ])

  def primary_key_field = "email"

  # Backstop round-robin for the funnel-stuck nudges. Freshness for users who
  # actually advance is handled event-driven by FunnelResyncTrigger (their
  # synced_at is nulled, jumping them to the front); this limit just bounds how
  # long anything those hooks miss can stay stale. 1000/min cycles ~29k users in
  # ~30min, so Loops properties for emails are fresh soon after a deploy.
  # Norairrecord's Faraday middleware paces requests to Airtable's 5 req/s
  # per-base limit on its own.
  def sync_limit = 100

  def field_mapping(user)
    address = user.addresses.first

    fields = {
      "first_name" => user.first_name,
      "last_name" => user.last_name,
      "display_name" => user.display_name,
      "email" => user.email,
      "slack_id" => user.slack_id,
      "avatar_url" => "https://cachet.hackclub.com/users/#{user.slack_id}/r",
      "has_commented" => user.comments.exists?,
      "has_some_role_of_access" => user.roles.any?,
      "hours" => user.all_time_coding_seconds&.fdiv(3600),
      "last_hackatime_activity_on" => user.last_hackatime_activity_on,
      "most_active_project" => user.most_active_project_title,
      "verification_status" => user.verification_status.to_s,
      "funnel_stage" => user.funnel_stage.to_s,
      "funnel_stage_entered_at" => user.funnel_stage_entered_at,
      "created_at" => user.created_at,
      "synced_at" => Time.now,
      "is_banned" => user.banned,
      "star_id" => user.id.to_s,
      "ref" => user.ref,
      # Comma-separated promo week numbers (e.g. "1,3"), blank for users who
      # earned none, so the Loops property clears rather than going stale.
      "Loops - stardanceWeeklyStickerEmail" => user.free_sticker_weeks.join(",")
    }

    if address.present?
      fields.merge!(
        "address_line_1" => address["line_1"],
        "address_line_2" => address["line_2"],
        "address_city" => address["city"],
        "address_state" => address["state"],
        "address_postal_code" => address["postal_code"],
        "address_country" => address["country"]
      )
    end

    fields.merge!(payout_loops_fields(user))
    fields.merge!(unshipped_loops_fields(user))
    fields
  end

  private

  # The user's biggest unshipped project (title, and ID for linking to it), a
  # rough stardust estimate for shipping it now, and how many other projects
  # also have unshipped time, for the "you've got unshipped work" email. The
  # estimate is unshipped hours at the user's own past payout rate (the typical
  # ship's rate if they've never been paid), plus today's Finality bonus while
  # it's on.
  # Always sent, blank when there's nothing to ship, so the Loops properties
  # clear rather than going stale.
  def unshipped_loops_fields(user)
    fields = {
      "Loops - stardanceUnshippedProject" => nil,
      "Loops - stardanceUnshippedProjectId" => nil,
      "Loops - stardanceUnshippedHours" => nil,
      "Loops - stardanceUnshippedStardust" => nil,
      "Loops - stardanceUnshippedOtherProjects" => nil
    }
    return fields if user.banned? || Project.shipping_closed?

    unshipped = user.unshipped_projects
    return fields if unshipped.empty?

    project, hours = unshipped.first

    rate = past_stardust_per_hour(user) || typical_stardust_per_hour
    fields.merge(
      "Loops - stardanceUnshippedProject" => project.title,
      "Loops - stardanceUnshippedProjectId" => project.id,
      "Loops - stardanceUnshippedHours" => hours.round(1),
      "Loops - stardanceUnshippedStardust" => (hours * rate * (1 + Finality.current_rate.to_f)).round,
      "Loops - stardanceUnshippedOtherProjects" => unshipped.size - 1
    )
  rescue => e
    Rails.logger.error("UserSyncJob unshipped_loops_fields failed for user #{user.id}: #{e.message}")
    Rails.error.report(e)
    {}
  end

  def past_stardust_per_hour(user)
    payout, hours = paid_ship_events.where(posts: { user_id: user.id })
                                    .pick(Arel.sql("SUM(payout)"), Arel.sql("SUM(hours_at_payout)"))
    payout.to_f / hours if hours.to_f.positive?
  end

  # Median rate across every paid ship, so a few long, top-rated ships don't
  # inflate the estimate for people who've never been paid. Once per job run.
  def typical_stardust_per_hour
    @typical_stardust_per_hour ||= paid_ship_events.pick(
      Arel.sql("PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY payout / hours_at_payout)")
    ).to_f
  end

  def paid_ship_events
    Post::ShipEvent.joins(:post).where("payout > 0 AND hours_at_payout > 0")
  end

  # Payout notification data as Loops contact properties, synced through the
  # `_users` Airtable table (the only sanctioned path to Loops — no direct API).
  # `Loops - stardancePayoutIssuedAt` is the timestamp property a Loops workflow
  # (or a filtered campaign) fires on; Stardust/Project + the Rec1-3 items are
  # templated into the email. All of these `Loops - stardancePayout*` fields exist
  # on the `_users` table. Recommendations come from ShopItem.affordable_for (full
  # balance + region + wishlist + live catalog). Per-user latest payout only (one
  # row per user); blank for users with no genuine ship-event payout; fails closed
  # to {} so it can never break the sync.
  def payout_loops_fields(user)
    # Only genuine positive payouts drive the email. Ship-event ledger entries
    # also include clawbacks (created_by "manual_ship_event_payout_reversal",
    # negative amount); if a reversal were the user's latest entry the email
    # would announce e.g. "-9 stardust", so scope to real payouts of amount > 0.
    entry = user.ledger_entries
                .where(ledgerable_type: "Post::ShipEvent", created_by: "ship_event_payout")
                .where("amount > 0")
                .order(created_at: :desc)
                .first
    return {} unless entry

    fields = {
      "Loops - stardancePayoutIssuedAt" => entry.created_at&.iso8601,
      "Loops - stardancePayoutStardust" => entry.amount&.to_i,
      "Loops - stardancePayoutProject"  => entry.ledgerable&.project&.title
    }

    urls     = Rails.application.routes.url_helpers
    opts     = ActionMailer::Base.default_url_options
    host     = opts[:host] || "stardance.hackclub.com"
    protocol = opts[:protocol] || "https"

    ShopItem.affordable_for(user, limit: 3).each_with_index do |item, i|
      n = i + 1
      fields["Loops - stardancePayoutRec#{n}Name"]  = item.name
      fields["Loops - stardancePayoutRec#{n}Price"] = item.recommended_price
      fields["Loops - stardancePayoutRec#{n}Url"]   = urls.shop_item_url(item, host:, protocol:)
    end

    fields
  rescue => e
    # Fail closed so a bad lookup never breaks the whole sync, but make it loud:
    # a systemic break here (renamed Airtable field, changed route, bad data)
    # silently drops the payout-email trigger for everyone, so surface it via
    # AppSignal rather than a warn line no one reads.
    Rails.logger.error("UserSyncJob payout_loops_fields failed for user #{user.id}: #{e.message}")
    Rails.error.report(e)
    {}
  end
end
