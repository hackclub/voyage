# frozen_string_literal: true

# Telescreen sends a webhook when a fraud case closes with an outcome, but none when one opens.
class FraudCaseSweepJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "fraud-case-sweep", duration: 30.minutes, on_conflict: :discard

  def perform
    return unless Fraud::Client.configured?

    projects = Project.including_deleted
    with_case = projects.where(fraud_project_id: Fraud::Client.new.open_case_project_ids)
    # updated_at stays as it was, because the owner sees it and reviewers' past reviews are sorted by it.
    with_case.where(fraud_case_open: false).update_all(fraud_case_open: true)
    projects.where(fraud_case_open: true).where.not(id: with_case.select(:id)).update_all(fraud_case_open: false)
  end
end
