# frozen_string_literal: true

class AddKindToLikes < ActiveRecord::Migration[8.1]
  def change
    add_column :likes, :kind, :integer, default: 0, null: false
  end
end
