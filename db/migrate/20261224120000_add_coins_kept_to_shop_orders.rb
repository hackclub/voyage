# frozen_string_literal: true

class AddCoinsKeptToShopOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :shop_orders, :coins_kept, :boolean, default: false, null: false
  end
end
