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
