# frozen_string_literal: true

class CreateCampaignPauses < ActiveRecord::Migration[8.1]
  def up
    create_table :campaign_pauses do |t|
      t.references :campaign_enrollment, null: false, foreign_key: true
      t.datetime :started_at, null: false
      t.datetime :ended_at

      t.timestamps
    end
    add_reference :ship_snapshots, :campaign_enrollment, foreign_key: { on_delete: :nullify }

    # When an enrollment was parked wasn't stored; the member's latest start on another campaign is the closest record.
    execute <<~SQL
      INSERT INTO campaign_pauses (campaign_enrollment_id, started_at, created_at, updated_at)
      SELECT e.id,
             GREATEST(e.started_at, (SELECT MAX(o.started_at) FROM campaign_enrollments o
                                     WHERE o.user_id = e.user_id AND o.id <> e.id)),
             NOW(), NOW()
      FROM campaign_enrollments e
      WHERE e.status = 1
    SQL

    # Ships still waiting on a decision keep counting for the campaign that's active now.
    execute <<~SQL
      UPDATE ship_snapshots s
      SET campaign_enrollment_id = e.id
      FROM projects p
      JOIN campaign_enrollments e ON e.user_id = p.user_id AND e.status = 0
      WHERE s.project_id = p.id AND s.verdict <> 1
    SQL
  end

  def down
    remove_reference :ship_snapshots, :campaign_enrollment, foreign_key: true
    drop_table :campaign_pauses
  end
end
