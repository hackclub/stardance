class AddPayoutLapseToPostShipEvents < ActiveRecord::Migration[8.1]
  def change
    add_column :post_ship_events, :payout_lapses_at, :datetime
    add_column :post_ship_events, :payout_lapsed_at, :datetime
  end
end
