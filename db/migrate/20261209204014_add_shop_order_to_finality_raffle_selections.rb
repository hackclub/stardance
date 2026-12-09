class AddShopOrderToFinalityRaffleSelections < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_reference :finality_raffle_selections, :shop_order, null: true,
                  index: { unique: true, algorithm: :concurrently }, foreign_key: { validate: false }
  end
end
