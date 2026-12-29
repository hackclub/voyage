# frozen_string_literal: true

class AddSlackDropFundedCoinsToShopOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :shop_orders, :slack_drop_funded_coins, :integer, null: false, default: 0
  end
end
