# frozen_string_literal: true

class AddFraudCaseOpenToProjects < ActiveRecord::Migration[8.1]
  def change
    add_column :projects, :fraud_case_open, :boolean, default: false, null: false
  end
end
