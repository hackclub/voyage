# frozen_string_literal: true

require "test_helper"

class ReviewerChecksTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  REPO = "maker/a-thing"
  RUNNING = /Some checks are still running/
  UNFINISHED = /Some checks didn't finish/

  setup do
    stub_github_repo(REPO, readme: "# A Thing\n\nIt sorts parcels.", paths: %w[README.md src/main.py])
    stub_page("https://a-thing.example")
    @owner = create_user
    @project = create_project(user: @owner, checks_passed: false)
    @run = ProjectCheckRun.start!(@project)
  end

  test "the member's results are ready before the reviewer-only checks run" do
    perform_enqueued_jobs(only: ProjectCheckJob)

    assert @run.reload.done?
    assert @run.usable_for?(@project)
    assert_empty @run.result_list.select(&:info?)
    assert_not_requested :get, /#{Regexp.escape(ships_url("/ships"))}/
    sign_in_as @owner
    get project_checks_path(@project)
    assert_select "[data-check-run-poll-value=false]"

    assert_match RUNNING, review_page("reviewer_checks_running")

    perform_enqueued_jobs(only: ReviewerCheckJob)
    page = review_page("reviewer_checks_finished")
    assert_no_match RUNNING, page
    assert_no_match UNFINISHED, page
    assert_match(/Commit history/, page)
    assert_equal %w[commit_history committed_binaries contributors duplicate_repo fork_of shipped_elsewhere],
                 @run.reload.result_list.select(&:info?).map(&:key).sort
  end

  test "a failed second job says so and leaves the member's results alone" do
    perform_enqueued_jobs(only: ProjectCheckJob)
    blocking = @run.reload.blocking_failures.map(&:key)
    assert_not_empty blocking
    ProjectChecks::Runner.define_singleton_method(:new) { |**| raise "no runner" }
    begin
      perform_enqueued_jobs(only: ReviewerCheckJob)
    ensure
      ProjectChecks::Runner.singleton_class.remove_method(:new)
    end

    assert @run.reload.reviewer_errored?
    assert @run.done?
    assert_equal blocking, ProjectCheckRun.find(@run.id).blocking_failures.map(&:key)
    page = review_page("reviewer_checks_failed")
    assert_match UNFINISHED, page
    assert_match(/README length/, page)
  end

  test "a second job that never ran stops saying it's running" do
    perform_enqueued_jobs(only: ProjectCheckJob)
    travel ProjectCheckRun::STALLED_AFTER + 1.minute do
      page = review_page
      assert_match UNFINISHED, page
      assert_no_match RUNNING, page
    end
  end

  test "an override and a ship made while the second job runs are kept" do
    perform_enqueued_jobs(only: ProjectCheckJob)
    loaded_by_job = ProjectCheckRun.find(@run.id)
    snapshot = ShipSnapshot.open!(@project, at: Time.current)
    @run.reload.update!(ship_snapshot: snapshot, overridden_keys: %w[readme_visual], override_reason: "seen it")

    loaded_by_job.perform_reviewer_checks!
    @run.reload
    assert_equal snapshot, @run.ship_snapshot
    assert_equal %w[readme_visual], @run.overridden_keys
    assert @run.reviewer_done?
    assert @run.result_list.any?(&:info?)
  end

  test "checking again while the second job is queued fills in both runs" do
    perform_enqueued_jobs(only: ProjectCheckJob)
    again = ProjectCheckRun.start!(@project)
    perform_enqueued_jobs(only: ProjectCheckJob)
    perform_enqueued_jobs(only: ReviewerCheckJob)

    assert @run.reload.reviewer_done?
    assert again.reload.reviewer_done?
  end

  test "a run from before the split shows its reviewer-only results" do
    @run.destroy!
    record_check_run(@project, results: [ ProjectChecks::Result.pass("fork_of", "info", "Not a fork.") ])

    page = review_page
    assert_match(/Fork/, page)
    assert_no_match RUNNING, page
    assert_no_match UNFINISHED, page
  end

  private

  def review_page(artifact = nil)
    sign_in_as(@admin ||= create_user(admin: true))
    get review_project_checks_path(@project)
    assert_response :success
    if artifact
      FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
      File.write(Rails.root.join("tmp/screenshots/#{artifact}.html"), response.body)
    end
    CGI.unescapeHTML(response.body)
  end
end
