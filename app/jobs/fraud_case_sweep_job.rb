# frozen_string_literal: true

# Telescreen sends a webhook when a fraud case closes with an outcome, but none when one opens.
class FraudCaseSweepJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "fraud-case-sweep", duration: 30.minutes, on_conflict: :discard

  def perform
    return unless Fraud::Client.configured?

    projects = Project.including_deleted
    with_case = projects.where(fraud_project_id: Fraud::Client.new.open_case_project_ids)
    with_case.where(fraud_case_open: false).update_all(fraud_case_open: true, updated_at: Time.current)
    projects.where(fraud_case_open: true).where.not(id: with_case.select(:id))
            .update_all(fraud_case_open: false, updated_at: Time.current)
  end
end
