class ValidateShopOrderOnFinalityRaffleSelections < ActiveRecord::Migration[8.1]
  def change
    validate_foreign_key :finality_raffle_selections, :shop_orders
  end
end
