# frozen_string_literal: true

class ProjectCheckJob < ApplicationJob
  queue_as :default

  discard_on ActiveJob::DeserializationError, ActiveRecord::RecordNotFound

  def perform(run_id)
    run = ProjectCheckRun.find(run_id)
    return unless run.queued?

    run.perform!
    ReviewerCheckJob.perform_later(run.id)
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { project_check_run_id: run_id })
  end
end
