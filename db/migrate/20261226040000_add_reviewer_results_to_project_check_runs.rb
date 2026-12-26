# frozen_string_literal: true

class AddReviewerResultsToProjectCheckRuns < ActiveRecord::Migration[8.1]
  def change
    add_column :project_check_runs, :reviewer_results, :jsonb, default: [], null: false
    add_column :project_check_runs, :reviewer_status, :integer
  end
end
