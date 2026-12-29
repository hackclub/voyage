# frozen_string_literal: true

class AddSlackDropBehaviorStateToSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :settings, :slack_drop_activity_score, :integer, null: false, default: 0
    add_column :settings, :slack_drop_last_drop_at, :datetime
    add_column :settings, :slack_drop_last_chatter_at, :datetime
    add_column :settings, :slack_drop_last_reaction_at, :datetime
    add_column :settings, :slack_drop_last_signal_at, :datetime
    add_column :settings, :slack_drop_daily_count, :integer, null: false, default: 0
    add_column :settings, :slack_drop_daily_count_on, :date
    add_column :settings, :slack_drop_chatter_enabled, :boolean, null: false, default: true
    add_column :settings, :slack_drop_reactions_enabled, :boolean, null: false, default: true
    add_column :settings, :slack_drop_status_enabled, :boolean, null: false, default: true
  end
end
