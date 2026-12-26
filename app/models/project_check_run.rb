# frozen_string_literal: true

# One pass of the automated checks over a project's repo and demo URLs. Immutable once done, apart from
# a reviewer overriding hard failures and the reviewer-only checks, which run in a second job.
class ProjectCheckRun < ApplicationRecord
  FRESH_FOR = 1.hour
  REUSE_FOR = 10.minutes
  # The :async adapter loses jobs on a restart; past this a run stuck in progress stops holding the owner up.
  STALLED_AFTER = 2.minutes

  belongs_to :project
  belongs_to :ship_snapshot, optional: true
  belongs_to :overridden_by, class_name: "User", optional: true

  enum :status, { queued: 0, running: 1, done: 2, errored: 3 }, validate: true
  # nil on runs from before the second job existed; their reviewer-only results are in results.
  enum :reviewer_status, { queued: 0, running: 1, done: 2, errored: 3 }, prefix: :reviewer, validate: { allow_nil: true }

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  # Overrides carry over while the URLs they were given for stay the same.
  def self.start!(project)
    previous = project.check_runs.newest_first.where.not(overridden_at: nil).first
    carried = previous&.matches?(project) ? previous.slice(:overridden_keys, :overridden_by_id, :overridden_at, :override_reason) : {}
    run = create!(project: project, repo_url: project.repo_url, demo_url: project.demo_url, **carried.symbolize_keys)
    ProjectCheckJob.perform_later(run.id)
    run
  end

  # The newest run still describing the project's current URLs, if it is recent enough to show again.
  def self.reusable_for(project)
    run = project.check_runs.newest_first.first
    run if run&.matches?(project) && run.ship_snapshot_id.nil? && (run.in_progress? || run.created_at > REUSE_FOR.ago)
  end

  def perform!
    update!(status: :running, started_at: Time.current)
    found = runner.call
    update!(status: :done, reviewer_status: :queued, results: found.map(&:to_h), commit_sha: runner.commit_sha,
            finished_at: Time.current)
  rescue StandardError => e
    update!(status: :errored, error: e.message.truncate(500), finished_at: Time.current)
    raise
  end

  # Writes only its own columns: the run may already be shipped or overridden.
  def perform_reviewer_checks!
    update!(reviewer_status: :running)
    found = runner.call(reviewer_only: true)
    update!(reviewer_status: :done, reviewer_results: found.map(&:to_h))
    @result_list = nil
  rescue StandardError
    update!(reviewer_status: :errored)
    raise
  end

  def reviewer_checks_running? = reviewer_in_progress? && finished_at > STALLED_AFTER.ago

  def reviewer_checks_unfinished? = reviewer_errored? || (reviewer_in_progress? && !reviewer_checks_running?)

  def in_progress? = queued? || running?

  def stalled? = in_progress? && created_at < STALLED_AFTER.ago

  def matches?(project) = repo_url.to_s == project.repo_url.to_s && demo_url.to_s == project.demo_url.to_s

  # A run that errored or stalled lets the owner ship; its failure is our problem, not theirs.
  def usable_for?(project)
    return false unless matches?(project) && ship_snapshot_id.nil?
    return true if errored? || stalled?

    done? && finished_at > FRESH_FOR.ago
  end

  def result_list = @result_list ||= (results + reviewer_results).map { |row| ProjectChecks::Result.from_h(row) }

  def reload(...)
    @result_list = nil
    super
  end

  def owner_results = result_list.reject(&:info?)

  def failures = result_list.select(&:failed?)

  def hard_failures = failures.select(&:hard?)

  def soft_failures = failures.select(&:soft?)

  def overridden?(result) = overridden_keys.include?(result.key)

  def blocking?(result) = result.hard? && result.failed? && !overridden?(result) && blocking_enabled?

  def blocking_failures = hard_failures.select { |result| blocking?(result) }

  # Hard failures turn into warnings when overridden or when blocking is switched off.
  def warnings = failures.select { |result| (result.hard? || result.soft?) && !blocking?(result) }

  def suggestions = failures.select(&:suggestion?)

  def unacknowledged(acknowledged) = warnings.reject { |result| Array(acknowledged).include?(result.key) }

  def acknowledged_keys
    @acknowledged_keys ||= Array(
      project.events.where(kind: [ :shipped, :reshipped ]).where("details->>'check_run_id' = ?", id.to_s)
             .pick(Arel.sql("details->'acknowledged_checks'"))
    )
  end

  def override!(keys:, by:, reason:)
    keys = Array(keys).map(&:to_s) & hard_failures.map(&:key)
    raise ArgumentError, "nothing to override" if keys.empty?

    transaction do
      update!(overridden_keys: (overridden_keys + keys).uniq, overridden_by: by,
              overridden_at: Time.current, override_reason: reason)
      project.events.create!(actor: by, kind: :checks_overridden, visibility: :internal, body: reason,
                             details: { "keys" => keys, "check_run_id" => id })
    end
  end

  private

  def runner = @runner ||= ProjectChecks::Runner.new(project: project, repo_url: repo_url, demo_url: demo_url)

  def reviewer_in_progress? = reviewer_queued? || reviewer_running?

  def blocking_enabled?
    @blocking_enabled = Setting.current.project_checks_blocking? if @blocking_enabled.nil?
    @blocking_enabled
  end
end
