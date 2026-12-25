# frozen_string_literal: true

# Flipper is configured automatically with the ActiveRecord adapter
# when flipper-active_record gem is loaded

require "flipper/adapters/active_record"

Rails.application.configure do
  config.flipper.preload = false
  config.flipper.memoize = false
end

# Ensure access flipper feature exists and is enabled globally by default
# This allows all existing users to continue accessing the app
Rails.application.config.after_initialize do
  begin
    # Skip Flipper setup if the tables haven't been created yet (e.g., during migrations)
    next unless ActiveRecord::Base.connection.table_exists?(:flipper_features)

    # Feature flags used throughout the codebase
    Flipper::Adapters::Strict.with_sync_mode do
      %w[
        shop_open
        shop_unlocked
        git_commit_2025-12-25
        voting
        shop_backlogged
        grant_stardust
        voting_locked
        unlimited_voting
        fraud_daily_summary
        shop_order_daily_summary
        shipping
        gorse_recommendations
        hardware_action_items
        hardware_review_undo
        ship_event_payouts
        finality_bonus
        finaleondemand
        disable_internal_sw_dash_reviews
        disable_recertification
        limit_recertifications
        no_shigimi_eyes
        ysws_review_flow
        virality_bonus
        virality_submissions
        ysws_review_shortcuts
        bukux2
        mihimode
        blackhole
        bukux3
        ddr
        wrong_tool_promo
        forge-promo
        terra-promo
        dayoneof-promo
        mipmap-promo
        fabricate-promo
        fabricate-cutscene-promo
        fallen-promo
        justin-melena
        late_mission_attach
        ship_ticker
      ].each { |flag| Flipper.add(flag) }
      Flipper.add(:bukux2_preview_complete) if Rails.env.development?

      unless Flipper.exist?(:platform_ads)
        Flipper.add(:platform_ads)
        Flipper.enable(:platform_ads)
      end
    end
  rescue StandardError => e
    Rails.logger.warn "Could not initialize flipper: #{e.message}"
  end
end
