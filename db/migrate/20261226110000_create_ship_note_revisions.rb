# frozen_string_literal: true

class CreateShipNoteRevisions < ActiveRecord::Migration[8.1]
  def change
    create_table :ship_note_revisions do |t|
      t.references :project_event, null: false, foreign_key: { on_delete: :cascade }
      t.text :body, null: false, default: ""
      t.datetime :created_at, null: false
    end
  end
end
