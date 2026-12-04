class ShipEventPayoutLapseJob < ApplicationJob
  queue_as :latency_5m

  def perform
    Post::ShipEvent.lapse_overdue_vote_deficit_payouts!
  end
end
