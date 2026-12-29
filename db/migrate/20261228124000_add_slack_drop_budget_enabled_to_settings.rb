# frozen_string_literal: true

class AddSlackDropBudgetEnabledToSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :settings, :slack_drop_budget_enabled, :boolean, null: false, default: false
  end
end
