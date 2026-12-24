# frozen_string_literal: true

require "test_helper"

class ReviewCommentsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @owner = create_user(username: "bramric")
    @reviewer = create_reviewer(username: "hornet")
    @other_reviewer = create_reviewer(username: "quirrel")
    @project = create_shipped_project(user: @owner, title: "Tide Clock")
    @project.reject!(reviewer: @reviewer, reason: "The demo link is broken.")
    @decision = @project.events.rejected.sole
    Notification.delete_all
  end

  test "the owner and any reviewer talk under a decision, each notified with a link they can open" do
    sign_in_as @owner
    assert_equal [ "reviewer" ], slack_categories { comment_on(@decision, "It works on my phone.") }
    question = @decision.review_comments.sole
    assert_redirected_to project_path(@project, anchor: dom_id(question))
    note = @reviewer.notifications.sole
    assert note.message?
    assert_equal review_project_path(@project, anchor: dom_id(question)), note.path
    assert_empty @other_reviewer.notifications

    sign_in_as @other_reviewer
    assert_equal %w[reviewer verdict], slack_categories { comment_on(@decision, "Which phone? @hornet") }.sort
    answer = @decision.review_comments.oldest_first.last
    assert_equal project_path(@project, anchor: dom_id(answer)), @owner.notifications.sole.path

    get review_project_path(@project)
    assert_select "##{dom_id(answer)}", text: /Which phone/
    save_page("review_comments_reviewer.html")

    sign_in_as @owner
    get project_path(@project)
    assert_select "##{dom_id(answer)}", text: /Which phone/
    save_page("review_comments_owner.html")
  end

  test "a second comment in a row reaches the bell but not Slack" do
    sign_in_as @owner
    comment_on(@decision, "It works on my phone.")

    assert_empty slack_categories { comment_on(@decision, "And on my laptop.") }
    assert_equal 2, @reviewer.notifications.count
    assert_equal [ "reviewer" ], slack_categories { comment_on(@decision, "@quirrel can you check?") }

    travel 2.days do
      sign_in_as @owner
      assert_equal %w[reviewer reviewer], slack_categories { comment_on(@decision, "Any news? @quirrel") }
    end
  end

  test "a removed comment leaves the bell, and so does every comment once the project is deleted" do
    sign_in_as @owner
    comment_on(@decision, "Wrong thread, sorry.")
    comment_on(@decision, "Is the demo fine now?")
    delete review_decision_comment_path(@decision, @decision.review_comments.oldest_first.first)

    sign_in_as @reviewer
    get notifications_path
    assert_no_match(/Wrong thread/, response.body)
    assert_match(/Is the demo fine now/, response.body)

    @project.update_columns(deleted_at: Time.current)
    get notifications_path
    assert_response :success
    assert_no_match(/Is the demo fine now/, response.body)
    assert_unanswered(nil)
    comment_on(@decision, "Too late.")
    assert_response :not_found
  end

  test "other members can't read, write or be told about a thread" do
    outsider = create_user(username: "cornifer")
    sign_in_as @owner
    comment_on(@decision, "Private question for @cornifer")
    comment = @decision.review_comments.sole
    assert_empty outsider.notifications

    sign_in_as outsider
    comment_on(@decision, "Let me in.")
    assert_response :not_found
    delete review_decision_comment_path(@decision, comment)
    assert_response :not_found
    patch dismiss_review_decision_comment_path(@decision, comment)
    assert_response :not_found
    assert_equal [ comment ], @decision.review_comments.to_a
  end

  test "the public page of an approved project shows no thread" do
    released = create_released_project(user: @owner)
    approval = released.events.approved.sole
    approval.review_comments.create!(author: @owner, body: "Private question")

    sign_in_as @owner
    get project_path(released)
    assert_select "##{dom_id(approval, :thread)}", text: /Private question/
    get project_path(released, view: "public")
    assert_response :success
    assert_no_match(/Private question/, response.body)

    sign_in_as create_user(username: "cornifer")
    get project_path(released)
    assert_response :success
    assert_no_match(/Private question/, response.body)
  end

  test "only shared decisions on a live, non-tutorial project can be discussed" do
    sign_in_as @owner
    comment_on(@project.events.shipped.first, "Hello?")
    assert_response :not_found

    tutorial = create_tutorial_project(@owner)
    approval = tutorial.events.approved.sole
    comment_on(approval, "Hello?")
    assert_response :not_found
    get project_path(tutorial)
    assert_select "##{dom_id(approval, :thread)}", count: 0
    assert_equal 0, ReviewComment.count
  end

  test "empty and oversized comments are refused" do
    sign_in_as @owner
    comment_on(@decision, " \u200B ")
    comment_on(@decision, "a" * (ReviewComment::MAX_LENGTH + 1))
    assert_equal 0, ReviewComment.count
  end

  test "people remove their own comments and admins remove any" do
    mine = @decision.review_comments.create!(author: @owner, body: "Mine.")
    theirs = @decision.review_comments.create!(author: @reviewer, body: "Theirs.")

    sign_in_as @owner
    delete review_decision_comment_path(@decision, theirs)
    assert_response :not_found
    delete review_decision_comment_path(@decision, mine)
    assert_equal [ theirs ], @decision.review_comments.reload.to_a

    sign_in_as create_user(admin: true)
    delete review_decision_comment_path(@decision, theirs)
    assert_equal 0, ReviewComment.count
  end

  test "a thread is listed as unanswered until a reviewer replies or dismisses it" do
    question = @decision.review_comments.create!(author: @owner, body: "Can you look again?")

    sign_in_as @owner
    get project_path(@project)
    assert_select ".chip", text: "Needs reply", count: 0
    patch dismiss_review_decision_comment_path(@decision, question)
    assert_response :not_found

    sign_in_as @other_reviewer
    assert_unanswered(/Can you look again/)
    save_page("review_comments_queue.html")
    get review_project_path(@project)
    assert_select ".chip", text: "Needs reply", count: 1

    patch dismiss_review_decision_comment_path(@decision, question)
    assert_unanswered(nil)

    @decision.review_comments.create!(author: @owner, body: "One more thing.")
    assert_unanswered(/One more thing/)
    comment_on(@decision, "Sure.")
    assert_unanswered(nil)
  end

  private

  def comment_on(decision, body) = post(review_decision_comments_path(decision), params: { body: body })

  def assert_unanswered(pattern)
    get review_root_path
    assert_response :success
    pattern ? assert_match(pattern, response.body) : assert_no_match(/Unanswered comments/, response.body)
  end

  def slack_categories
    already = enqueued_jobs.size
    yield
    enqueued_jobs.drop(already).select { |job| job["job_class"] == "SlackDmJob" }
                 .map { |job| job["arguments"].first["category"] }
  end

  def save_page(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots", name), response.body)
  end
end
