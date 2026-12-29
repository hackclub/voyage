# frozen_string_literal: true

class AddFundsSlackDropsToShopItems < ActiveRecord::Migration[8.1]
  def change
    add_column :shop_items, :funds_slack_drops, :boolean, null: false, default: false
    add_index :shop_items, :funds_slack_drops
  end
end
