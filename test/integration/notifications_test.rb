# frozen_string_literal: true

require "test_helper"

class NotificationsTest < ActionDispatch::IntegrationTest
  test "a review leaves a notification with the reward behind it" do
    project = create_shipped_project
    project.approve!(reviewer: create_reviewer, message: "Good.", justification: nil, high_quality: true)

    note = project.user.notifications.review.last
    assert note
    assert_match(/approved/, note.title)
    assert_equal "approved", note.payload["verdict"]
    assert note.payload["gem"]
    assert_equal project_path(project), note.path
  end

  test "a rejection leaves a notification too, with the reason" do
    project = create_shipped_project
    project.reject!(reviewer: create_reviewer, reason: "Nearly there.")

    note = project.user.notifications.review.last
    assert_equal "rejected", note.payload["verdict"]
    assert_equal "Nearly there.", note.body
  end

  test "a comment on someone's page notifies them, and your own page stays quiet" do
    owner = create_veteran(name: "Cornifer", email: "cornifer@example.com", username: "cornifer")
    visitor = create_veteran(name: "Quirrel", email: "quirrel@example.com", username: "quirrel")

    sign_in_as(visitor)
    post profile_comments_path(username: "cornifer"), params: { body: "Nice map." }
    note = owner.notifications.comment.last
    assert note
    assert_match(/quirrel/, note.title)
    assert_match(/#profile_comment_\d+\z/, note.path)

    sign_in_as(owner)
    post profile_comments_path(username: "cornifer"), params: { body: "Talking to myself." }
    assert_equal 1, owner.notifications.count
  end

  test "a comment on your own devlog stays quiet, and only your own rows are marked read" do
    owner = create_veteran(name: "Cornifer", email: "cornifer@example.com", username: "cornifer")
    devlog = create_devlog(create_shipped_project(user: owner))
    other = create_veteran(name: "Quirrel", email: "quirrel@example.com", username: "quirrel")
    Notification.record!(user: other, kind: :streak, title: "Your 2-day streak is at risk", path: "/home")

    sign_in_as(owner)
    post devlog_comments_path(devlog), params: { body: "Note to self." }
    assert_equal 0, owner.notifications.count

    post read_notifications_path
    assert_equal 1, other.notifications.unread.count
  end

  test "a row whose project was taken down is not shown" do
    project = create_shipped_project
    project.approve!(reviewer: create_reviewer, message: "Good.", justification: nil)
    project.update_columns(deleted_at: Time.current)
    Notification.where(user: project.user, subject_id: nil).delete_all
    sign_in_as(project.user)

    get overview_path
    assert_select ".alerts__item", count: 0
  end

  test "comment and mention rows about a deleted project's devlog are not shown" do
    owner = create_user(username: "bramric")
    project = create_project(user: owner)
    devlog = create_devlog(project)
    friend = create_user(username: "cornifer")
    sign_in_as create_user(username: "quirrel")
    post devlog_comments_path(devlog), params: { body: "Look at this, @cornifer." }
    assert friend.notifications.mention.exists?
    assert owner.notifications.comment.exists?

    project.update_columns(deleted_at: Time.current)

    sign_in_as friend
    get notifications_path
    assert_no_match(/Look at this/, response.body)
    File.write(Rails.root.join("tmp/screenshots/notifications_deleted_project.html"), response.body)
    sign_in_as owner
    get notifications_path
    assert_no_match(/Look at this/, response.body)
  end

  test "repeated comments from one member stay one unread row per devlog or profile" do
    owner = create_user(username: "bramric")
    devlog = create_devlog(create_shipped_project(user: owner))
    earlier = create_user(username: "cornifer")
    sign_in_as earlier
    post devlog_comments_path(devlog), params: { body: "First." }

    sign_in_as create_user(username: "zote")
    3.times { |n| post devlog_comments_path(devlog), params: { body: "Spam #{n}." } }
    3.times { |n| post profile_comments_path(username: "bramric"), params: { body: "Profile spam #{n}." } }

    assert_equal 1, earlier.notifications.comment.count
    assert_equal 3, owner.notifications.comment.count
    assert_equal [ "Spam 2.", "Profile spam 2.", "First." ].sort, owner.notifications.comment.pluck(:body).sort

    sign_in_as owner
    post read_notifications_path
    sign_in_as User.find_by(username: "zote")
    post devlog_comments_path(devlog), params: { body: "After reading." }
    assert_equal 4, owner.notifications.comment.count

    sign_in_as owner
    get notifications_path
    File.write(Rails.root.join("tmp/screenshots/notifications_comment_collapse.html"), response.body)
  end

  test "likes on one devlog in a day become one notification that names the latest fan" do
    owner = create_user(username: "bramric", time_zone: "UTC")
    project = create_shipped_project(user: owner)
    devlog = create_devlog(project)
    fans = %w[cornifer quirrel zote].map { |name| create_user(username: name) }

    travel_to(Time.utc(2026, 10, 6, 9)) do
      fans.each do |fan|
        sign_in_as(fan)
        post devlog_like_path(devlog)
      end
      sign_in_as(fans.first)
      delete devlog_like_path(devlog)
      post devlog_like_path(devlog)
    end

    notes = owner.notifications.like
    assert_equal 1, notes.count
    assert_equal "@zote and 2 others reacted to your devlog for #{project.title}", notes.first.title
    assert_equal devlog_link_path(devlog), notes.first.path

    travel_to(Time.utc(2026, 10, 7, 9)) do
      sign_in_as(create_user(username: "hornet"))
      post devlog_like_path(devlog)
    end
    assert_equal [ "@hornet reacted to your devlog for #{project.title}" ], owner.notifications.like.newest_first.limit(1).pluck(:title)
    assert_equal 2, owner.notifications.like.count

    sign_in_as(owner)
    get overview_path
    assert_select ".alerts__item--unread .alerts__title", text: /@hornet reacted to your devlog/
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/like_notifications.html"), response.body)
  end

  test "follows of a member and of a project notify the owner, once per follower" do
    owner = create_user(username: "bramric")
    project = create_shipped_project(user: owner)
    fan = create_user(username: "cornifer")
    sign_in_as(fan)

    post follows_path, params: { followable_type: "User", followable_id: owner.id }
    post follows_path, params: { followable_type: "Project", followable_id: project.id }
    sign_in_as(create_user(username: "quirrel"))
    post follows_path, params: { followable_type: "User", followable_id: owner.id }

    titles = owner.notifications.follow.order(:id).pluck(:title)
    assert_equal [ "@quirrel and 1 other followed you", "@cornifer followed #{project.title}" ], titles
  end
end
