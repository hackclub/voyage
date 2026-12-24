# frozen_string_literal: true

class AddAwardedStreakFreezesToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :streak_freezes_awarded, :integer, default: 0, null: false
    add_column :users, :streak_freezes_awarded_on, :date
  end
end
