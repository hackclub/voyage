# frozen_string_literal: true

require "test_helper"

class ReviewNotesTest < ActionDispatch::IntegrationTest
  setup do
    @project = create_shipped_project
    @reviewer = create_reviewer
    @project.reject!(reviewer: @reviewer, reason: "The demo link is broken.")
    @note = @project.events.rejected.sole
  end

  test "the reviewer can edit their feedback without changing the decision" do
    sign_in_as @reviewer
    get review_project_path(@project)
    assert_select "a[href=?]", edit_review_project_review_note_path(@project, @note), text: "Edit note"

    get edit_review_project_review_note_path(@project, @note)
    assert_response :success
    patch review_project_review_note_path(@project, @note), params: { review_note: { body: "Please fix the demo link." } }
    assert_redirected_to review_project_path(@project, anchor: @note.anchor)
    assert_equal "Please fix the demo link.", @note.reload.body
    assert @project.reload.rejected?
    audit = AdminAction.find_by!(target: @note, action: "review.note_edited")
    assert_equal @reviewer, audit.actor
    assert_equal "The demo link is broken.", audit.details.dig("body", "from")
  end

  test "another reviewer and the participant cannot edit the note" do
    [ create_reviewer, @project.user ].each do |user|
      sign_in_as user
      patch review_project_review_note_path(@project, @note), params: { review_note: { body: "Changed" } }
      assert_response :not_found
    end
    assert_equal "The demo link is broken.", @note.reload.body
  end

  test "blank and oversized notes are rejected" do
    sign_in_as @reviewer
    [ " ", "a" * 5_001 ].each do |body|
      patch review_project_review_note_path(@project, @note), params: { review_note: { body: body } }
      assert_response :unprocessable_content
      assert_equal "The demo link is broken.", @note.reload.body
    end
  end

  test "an admin can correct a review and unrelated events cannot be edited" do
    sign_in_as create_user(admin: true)
    patch review_project_review_note_path(@project, @note), params: { review_note: { body: "Updated feedback." } }
    assert_response :redirect
    shipped = @project.events.shipped.sole
    patch review_project_review_note_path(@project, shipped), params: { review_note: { body: "Changed" } }
    assert_response :not_found
  end

  test "editing an approval leaves its payout and verdict unchanged" do
    project = create_shipped_project
    project.approve!(reviewer: @reviewer, message: "Looks good.", justification: "Commits match.")
    note = project.events.approved.sole
    payout = ReviewPayout.find_by!(project_event: note)
    amounts = payout.attributes.slice("cents", "seconds", "verdict", "released_at")

    sign_in_as @reviewer
    patch review_project_review_note_path(project, note), params: { review_note: { body: "Demo works." } }
    assert_response :redirect
    assert project.reload.approved?
    assert_equal "Demo works.", note.reload.body
    assert_equal amounts, payout.reload.attributes.slice("cents", "seconds", "verdict", "released_at")
  end
end
