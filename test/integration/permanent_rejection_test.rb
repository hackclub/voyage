# frozen_string_literal: true

require "test_helper"

class PermanentRejectionTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin = create_user(admin: true, name: "Elderbug")
    @project = create_shipped_project(user: connected_user, hackatime_names: %w[alpha])
    record_ship_hours(@project, seconds: 4 * 3600)
  end

  def approve!(integrity: :pending)
    @project.update_columns(fraud_project_id: "joe-1", integrity_status: Project.integrity_statuses[integrity])
    reviewer = create_reviewer
    @project.approve!(reviewer: reviewer, message: "Good.", justification: "Solid.",
                      hours: @project.next_hour_review(reviewer: reviewer))
    @project.reload
  end

  def reject_permanently(reason: "The tracked time was faked.")
    sign_in_as @admin
    post reject_permanently_admin_project_path(@project), params: { reason: reason }
    @project.reload
  end

  def reship
    sign_in_as @project.user
    post ship_project_path(@project), params: {
      project: { project_type: "software", platforms: %w[web], used_tutorial: "false", reship_summary: "Fixed it." }
    }
    @project.reload
  end

  def assert_not_shippable
    assert @project.rejected?
    assert @project.permanently_rejected?
    reship
    assert @project.rejected?
  end

  def save_body(name)
    path = Rails.root.join("tmp/screenshots/permanent-rejection/#{name}.html")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, response.body)
  end

  test "a flagged approval waiting on the fraud check is reverted, leaves the queue and can't be shipped again" do
    approve!
    @project.flag!(actor: @admin, body: "Also sent to another program.")
    reject_permanently

    assert_not_shippable
    assert_not @project.flagged?
    assert_empty @project.hour_reviews.live
    sign_in_as @admin
    get review_projects_path(list: "flagged")
    assert_select "a[href^=?]", review_project_path(@project), count: 0

    get admin_project_path(@project)
    assert_select "form[action=?]", allow_reships_admin_project_path(@project)
    assert_select "form[action=?]", reopen_admin_project_path(@project), count: 0
    save_body("admin")

    sign_in_as @project.user
    get project_path(@project)
    assert_select ".project-ship", count: 0
    assert_select "#ship-blockers", text: /permanently rejected/
    save_body("member")
  end

  test "a paid approval loses its coins" do
    approve!(integrity: :passed)
    assert LedgerEntry.paid?(user: @project.user, kind: :approved, source: @project)
    reject_permanently

    assert_not_shippable
    assert_not LedgerEntry.paid?(user: @project.user, kind: :approved, source: @project)
  end

  test "an already rejected project can be permanently rejected" do
    @project.reject!(reviewer: create_reviewer, reason: "The demo link is dead.")
    reject_permanently

    assert_not_shippable
    assert_match "can't be shipped again", @project.events.shared.where(kind: :rejected).last.body
  end

  test "a waiting project can't be shipped again until an admin allows reships" do
    reject_permanently
    assert_not_shippable

    sign_in_as @admin
    post allow_reships_admin_project_path(@project), params: { reason: "The ban was lifted." }
    assert @project.reload.rejected?

    reship
    assert @project.submitted?
  end

  def post_outcome(status, at:)
    post fraud_webhook_path, params: {
      event: "outcome.set", projectId: "joe-1",
      outcome: { status: status, trustScore: 2, reason: "Matches a banned account.", reviewedAt: at.iso8601 }
    }, as: :json
    assert_response :success
    @project.reload
  end

  def clear_outcome(at:)
    post fraud_webhook_path, params: { event: "outcome.cleared", projectId: "joe-1", previousStatus: "rejected",
                                       clearedAt: at.iso8601 }, as: :json
    assert_response :success
    @project.reload
  end

  def bell_titles = @project.user.notifications.order(:id).pluck(:title)

  test "a failed fraud check permanently rejects an approved project" do
    approve!
    post_outcome("rejected", at: 3.hours.ago)

    assert_not_shippable
    assert_not @project.flagged?
    assert_empty @project.hour_reviews.live
    assert_includes bell_titles, "#{@project.title} was permanently rejected"

    get project_path(@project)
    assert_select "#ship-blockers", text: /permanently rejected/
    assert_select ".timeline-entry", text: /#{Keep::NAME}\s+reverted the approval/
    assert_not_includes response.body, "Matches a banned account"
    save_body("member-failed-check")
  end

  test "a failed fraud check permanently rejects a waiting project and an already rejected one" do
    @project.update_columns(fraud_project_id: "joe-1", integrity_status: Project.integrity_statuses[:pending])
    post_outcome("rejected", at: 3.hours.ago)
    assert_not_shippable

    @project = create_shipped_project(user: @project.user, title: "Second")
    @project.reject!(reviewer: create_reviewer, reason: "The demo link is dead.")
    @project.record_integrity!(passed: false)
    assert @project.reload.permanently_rejected?
  end

  test "a failed fraud check removes the coins paid for a deleted project" do
    approve!(integrity: :passed)
    paid = @project.paid_coins
    assert_operator paid, :>, 0
    before = @project.user.ledger_entries.sum(:coins)
    @project.update_columns(deleted_at: Time.current)
    post fraud_webhook_path, params: {
      event: "outcome.set", projectId: "joe-1", outcome: { status: "rejected", reviewedAt: Time.current.iso8601 }
    }, as: :json

    project = Project.including_deleted.find(@project.id)
    assert_equal before - paid, project.user.ledger_entries.sum(:coins)
    assert project.flagged?
  end

  test "Telescreen clearing the failed check lets the member ship again" do
    approve!
    post_outcome("rejected", at: 3.hours.ago)
    assert_enqueued_jobs(1, only: SlackDmJob) { clear_outcome(at: 2.hours.ago) }

    assert @project.rejected?
    assert_not @project.permanently_rejected?
    assert_equal 1, bell_titles.count("You can ship #{@project.title} again")

    reship
    assert @project.submitted?
  end

  test "Telescreen changing the outcome to approved lets the member ship again" do
    approve!
    post_outcome("rejected", at: 3.hours.ago)
    post_outcome("approved", at: 2.hours.ago)

    assert @project.rejected?
    assert_not @project.permanently_rejected?
    assert_equal 1, bell_titles.count("You can ship #{@project.title} again")
  end

  test "an admin can allow reships after a failed fraud check" do
    approve!
    post_outcome("rejected", at: 3.hours.ago)

    sign_in_as @admin
    post allow_reships_admin_project_path(@project), params: { reason: "The check was wrong." }
    reship
    assert @project.submitted?
  end

  test "an admin's own permanent rejection stays when Telescreen reverses a failed check" do
    approve!
    reject_permanently
    post_outcome("rejected", at: 3.hours.ago)
    clear_outcome(at: 2.hours.ago)
    assert @project.permanently_rejected?

    post_outcome("approved", at: 1.hour.ago)
    assert_not_shippable
  end

  test "a blank reason, a reviewer and the owner are refused" do
    reject_permanently(reason: " ")
    assert_not @project.permanently_rejected?

    sign_in_as create_reviewer
    post reject_permanently_admin_project_path(@project), params: { reason: "Fraud." }
    assert_response :not_found

    @project.update_columns(user_id: @admin.id)
    reject_permanently
    assert_not @project.permanently_rejected?
  end
end
