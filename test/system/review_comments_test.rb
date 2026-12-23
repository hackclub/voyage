# frozen_string_literal: true

require "application_system_test_case"

class ReviewCommentsSystemTest < ApplicationSystemTestCase
  setup do
    @owner = create_user(username: "bramric")
    @reviewer = create_reviewer(username: "hornet")
    @project = create_shipped_project(user: @owner, title: "Tide Clock")
    @project.reject!(reviewer: @reviewer, reason: "The demo link is broken.")
    @decision = @project.events.rejected.sole
  end

  test "the owner asks under a rejection and a reviewer answers after a reship" do
    sign_in_as @owner
    visit project_path(@project)
    screenshot("review_comments_owner_card")
    within(".outcome") { click_link "Reply" }
    within "#thread_project_event_#{@decision.id}" do
      assert_field "Reply", focused: true
      send_keys "It works on my phone. Which browser did you use?"
      click_button "Reply"
      assert_text "Which browser did you use?"
      assert_selector "summary", text: "1 comment"
      assert_button "Reply", focused: true
      assert_text "Only you and reviewers can read this."
    end
    screenshot("review_comments_owner")

    visit project_path(@project)
    within(".outcome") { click_link "1 comment" }
    assert_field "Reply", focused: true

    # The reship folds everything before it, which must not hide a thread that needs a reply.
    @project.events.create!(actor: @owner, kind: :reshipped, visibility: :shared, created_at: 1.minute.from_now)
    sign_in_as @reviewer
    visit review_root_path
    assert_text "Unanswered comments"
    screenshot("review_comments_queue")
    click_link "Tide Clock", match: :first

    within "#thread_project_event_#{@decision.id}" do
      assert_text "Needs reply"
      screenshot("review_comments_reviewer")
      assert_text "Only @bramric and reviewers can read this."
      fill_in "Reply", with: "Firefox."
      click_button "Reply"
      assert_text "Firefox."
      assert_no_text "Needs reply"
    end
  end

  test "the thread fits a phone in dark mode" do
    @decision.review_comments.create!(author: @owner, body: "It works on my phone. #{'verylongword' * 12}")
    sign_in_as @reviewer
    execute_script("document.cookie = 'theme=dark; path=/'")
    page.current_window.resize_to(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    visit review_project_path(@project, anchor: @decision.anchor)

    assert_selector "html[data-theme='dark']"
    thread = find("#thread_project_event_#{@decision.id}")
    page.execute_script("arguments[0].scrollIntoView({ block: 'center' })", thread)
    screenshot("review_comments_mobile_dark")
    assert page.evaluate_script("arguments[0].scrollWidth <= arguments[0].clientWidth", thread)

    sign_in_as @owner
    visit project_path(@project)
    find(".outcome").click_link("1 comment")
    assert_field "Reply", focused: true
    screenshot("review_comments_owner_mobile")
  end
end
