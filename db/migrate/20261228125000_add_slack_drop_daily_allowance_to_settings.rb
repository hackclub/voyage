# frozen_string_literal: true

class AddSlackDropDailyAllowanceToSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :settings, :slack_drop_daily_allowance, :integer, null: false, default: 0
    add_column :settings, :slack_drop_allowance_granted_on, :date
  end
end
