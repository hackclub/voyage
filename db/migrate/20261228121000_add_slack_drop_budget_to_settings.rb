# frozen_string_literal: true

class AddSlackDropBudgetToSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :settings, :slack_drop_coin_balance, :integer, null: false, default: 0
    add_column :settings, :slack_drop_total_donated, :integer, null: false, default: 0
    add_column :settings, :slack_drop_donations_enabled, :boolean, null: false, default: true
  end
end
