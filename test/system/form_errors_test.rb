# frozen_string_literal: true

require "application_system_test_case"

class FormErrorsSystemTest < ApplicationSystemTestCase
  test "a corrected field that is too long stays in the field" do
    reviewer, project, = returned_review
    sign_in_as reviewer
    visit review_project_path(project)
    typed = "Checked commit a1b2c3. " * 220
    fill_in "Technical features", with: typed

    click_button "Save"

    assert_selector ".toast[role=alert]", text: "Each field must be 5,000 characters or fewer."
    assert_current_path review_project_path(project)
    assert_field "Technical features", with: typed
    screenshot "form-errors/return-too-long"
  end

  test "a return reason that is too long stays in the field" do
    reviewer = create_reviewer(name: "Cloth")
    project = create_shipped_project(title: "Mantis Claw")
    project.approve!(reviewer: reviewer, message: "Good.", justification: nil,
                     hours: project.next_hour_review(reviewer: reviewer))
    review = project.reload.hour_reviews.sole
    review.update!(airtable_record_id: "recExp", exported_at: Time.current)
    sign_in_as create_user(admin: true, name: "Elderbug")
    visit review_unified_review_path(review)
    typed = "The justification skips the AI hours. " * 60
    fill_in "return_reason", with: typed

    click_button "Return"

    assert_selector ".toast[role=alert]", text: "That reason is too long."
    assert_field "return_reason", with: typed
    screenshot "form-errors/unified-return-too-long"
  end

  test "an eleventh comment in a minute keeps its text and says to wait" do
    owner = create_veteran(name: "Quirrel", username: "quirrel")
    sign_in_as create_veteran(name: "Cornifer", username: "cornifer")
    visit profile_path(owner.username)
    10.times do |n|
      fill_in "note_body", with: "Comment #{n}"
      click_button "Comment"
      assert_selector ".comment", text: "Comment #{n}"
    end

    fill_in "note_body", with: "One more thing about your map"
    click_button "Comment"

    assert_selector ".toast[role=alert]", text: "Wait a minute, then try again."
    assert_field "note_body", with: "One more thing about your map"
    assert_no_selector ".comment", text: "One more thing about your map"
    screenshot "form-errors/comment-throttled"
  end

  private

  def returned_review
    admin = create_user(admin: true, name: "Elderbug")
    reviewer = create_reviewer(name: "Cloth")
    project = create_shipped_project(title: "Mantis Claw")
    project.approve!(reviewer: reviewer, message: "Good.", justification: nil,
                     hours: project.next_hour_review(reviewer: reviewer))
    review = project.reload.hour_reviews.sole
    ReviewReturn.create!(hour_review: review, requested_by: admin, reason: "Say which commits you checked.")
    [ reviewer, project, review ]
  end
end
