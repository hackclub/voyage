# frozen_string_literal: true

class AddLeaderboardHiddenToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :leaderboard_hidden, :boolean, default: false, null: false
  end
end
