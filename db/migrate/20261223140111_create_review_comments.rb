# frozen_string_literal: true

class CreateReviewComments < ActiveRecord::Migration[8.1]
  def change
    create_table :review_comments do |t|
      t.references :project_event, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :author, null: false, foreign_key: { to_table: :users }
      t.text :body, null: false
      t.datetime :dismissed_at
      t.timestamps
    end
    add_index :review_comments, %i[project_event_id created_at]
  end
end
