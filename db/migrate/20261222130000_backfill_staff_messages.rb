# frozen_string_literal: true

# Staff messages sent before the messages page existed are only in notifications. Their sender isn't stored
# there, so author_id stays nil.
class BackfillStaffMessages < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      INSERT INTO staff_messages (user_id, body, reply, read_at, created_at, updated_at)
      SELECT n.user_id, n.body, FALSE, n.read_at, n.created_at, n.created_at
      FROM notifications n
      WHERE n.kind = 11
        AND n.subject_id IS NULL
        AND n.body IS NOT NULL
        AND n.title LIKE '% sent you a message'
        AND NOT EXISTS (
          SELECT 1 FROM staff_messages s
          WHERE s.user_id = n.user_id AND s.body = n.body AND s.reply = FALSE AND s.created_at = n.created_at
        )
    SQL
  end

  def down; end
end
