# frozen_string_literal: true

require "application_system_test_case"

class PermanentRejectionSystemTest < ApplicationSystemTestCase
  test "an admin permanently rejects an approved project and the member sees it" do
    project = create_shipped_project(user: connected_user)
    project.update_columns(fraud_project_id: "joe-1", integrity_status: Project.integrity_statuses[:pending])
    record_ship_hours(project, seconds: 4 * 3600)
    reviewer = create_reviewer
    project.approve!(reviewer: reviewer, message: "Good.", justification: "Solid.",
                     hours: project.next_hour_review(reviewer: reviewer))

    sign_in_as create_user(admin: true)
    visit admin_project_path(project)
    form = find("form[action='#{reject_permanently_admin_project_path(project)}']")
    form.fill_in "Reason", with: "The tracked time was faked."
    scroll_to form, align: :center
    screenshot "permanent-rejection/admin-before"
    accept_confirm { form.click_button "Reject permanently" }

    assert_text "Project permanently rejected."
    scroll_to find("form[action='#{allow_reships_admin_project_path(project)}']"), align: :center
    screenshot "permanent-rejection/admin-after"

    sign_in_as project.user
    visit project_path(project)
    assert_text "You can't ship it again."
    assert_no_selector ".project-ship"
    assert_no_button "Post devlog"
    screenshot "permanent-rejection/member"
  end
end
