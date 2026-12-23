# frozen_string_literal: true

require "test_helper"

class ReviewRepliesTest < ActionDispatch::IntegrationTest
  setup do
    @project = create_shipped_project
    @reviewer = create_reviewer
    @project.reject!(reviewer: @reviewer, reason: "The demo doesn't load.")
    @review = @project.events.rejected.sole
  end

  def reply(body, review: @review)
    post project_review_replies_path(@project), params: { review_event_id: review.id, body: body }
  end

  test "the maker and original reviewer can reply on the same decision" do
    sign_in_as @project.user
    assert_difference -> { @project.events.count }, 1 do
      reply("Which browser did you use?")
    end
    assert_redirected_to project_path(@project, anchor: @review.anchor)
    assert Notification.exists?(user: @reviewer, kind: :message, subject: @project)

    sign_in_as @reviewer
    assert_difference -> { @project.events.count }, 1 do
      reply("Firefox on Linux.")
    end
    assert_redirected_to review_project_path(@project, anchor: @review.anchor)
    assert Notification.exists?(user: @project.user, kind: :message, subject: @project)

    get review_project_path(@project)
    assert_select "li##{@review.anchor}" do
      assert_select "p", text: "Which browser did you use?"
      assert_select "p", text: "Firefox on Linux."
    end
    sign_in_as @project.user
    get project_path(@project)
    assert_select "li##{@review.anchor} p", text: "Firefox on Linux."
    assert @project.reload.rejected?
    assert_equal "The demo doesn't load.", @review.reload.body
  end

  test "other users and unrelated or internal events cannot receive replies" do
    other = create_reviewer
    sign_in_as other
    reply("Unrelated")
    assert_response :not_found

    internal = @project.events.create!(actor: @reviewer, kind: :justified, visibility: :internal, body: "Staff only")
    sign_in_as @project.user
    reply("Private", review: internal)
    assert_response :not_found
    another = create_shipped_project
    another.reject!(reviewer: @reviewer, reason: "Other project")
    reply("Wrong project", review: another.events.rejected.sole)
    assert_response :not_found
  end

  test "empty and oversized replies are rejected" do
    sign_in_as @project.user
    [ "  ", "a" * 5_001 ].each do |body|
      assert_no_difference -> { @project.events.count } do
        reply(body)
      end
      assert_response :redirect
      assert flash[:alert].present?
    end
  end
end
