#!/usr/bin/env ruby
# frozen_string_literal: true

# Gives every payout held for a vote deficit a lapse deadline and DMs its owner.
# ShipEventPayoutLapseJob lapses the payouts still held once the deadline passes.
#
# Usage:
#   bin/rails runner script/warn_vote_deficit_lapse.rb                    # Dry run: counts only
#   SENT_BY_USER_ID=123 bin/rails runner script/warn_vote_deficit_lapse.rb --send

require_relative "../config/environment"

DEADLINE = Time.utc(2026, 12, 20, 23, 59)
DEADLINE_LABEL = "Sunday 23:59 UTC (Dec 20)"
BLOCKS_PATH = "notifications/payouts/vote_deficit_lapse_warning"

send_messages = ARGV.include?("--send")

held_by_user = Post::ShipEvent.ready_for_payout
  .payout_not_lapsed
  .includes(:mission_submission, post: [ :project, :user ])
  .select(&:held_for_vote_deficit?)
  .group_by(&:payout_recipient)

reachable, unreachable = held_by_user.partition { |user, _| user.slack_id.present? }

puts "Users with held payouts: #{held_by_user.size} (#{held_by_user.values.sum(&:size)} ships)"
puts "Votes needed to clear them all: #{held_by_user.keys.sum { |user| -user.vote_balance }}"
puts "Skipped, no Slack ID (no deadline set): #{unreachable.size}"

unless send_messages
  puts "Dry run. Pass --send to set deadlines and send DMs."
  exit
end

sender = User.find(ENV.fetch("SENT_BY_USER_ID"))

PaperTrail.request(whodunnit: sender.id.to_s) do
  PaperTrail::Version.create!(
    item_type: "User",
    item_id: sender.id,
    event: "mass_dm_sent",
    whodunnit: sender.id.to_s,
    object_changes: {
      recipient_count: reachable.size,
      block_path: BLOCKS_PATH,
      reason: "vote_deficit_lapse_warning",
      deadline: DEADLINE.iso8601
    }.to_json
  )

  reachable.each do |user, ship_events|
    ship_events.each { |ship_event| ship_event.update!(payout_lapses_at: DEADLINE) }

    votes_needed = -user.vote_balance
    SendSlackDmJob.perform_later(
      user.slack_id,
      "Cast #{votes_needed} more #{'vote'.pluralize(votes_needed)} by #{DEADLINE_LABEL} or your held Stardust lapses permanently.",
      blocks_path: BLOCKS_PATH,
      locals: {
        project_titles: ship_events.map { |ship_event| ship_event.project&.title || "your ship" },
        votes_needed: votes_needed,
        deadline: DEADLINE_LABEL
      },
      sent_by_id: sender.id
    )
  end
end

puts "Deadlines set and DMs enqueued for #{reachable.size} users."
