# frozen_string_literal: true

class ReviewerCheckJob < ApplicationJob
  queue_as :default
  # After ProjectCheckJob, which a member is waiting for.
  queue_with_priority 10

  def perform(run_id)
    run = ProjectCheckRun.find(run_id)
    return unless run.reviewer_queued?

    run.perform_reviewer_checks!
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { project_check_run_id: run_id })
  end
end
