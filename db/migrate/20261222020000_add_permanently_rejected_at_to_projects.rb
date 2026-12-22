# frozen_string_literal: true

class AddPermanentlyRejectedAtToProjects < ActiveRecord::Migration[8.1]
  def change
    add_column :projects, :permanently_rejected_at, :datetime
  end
end
