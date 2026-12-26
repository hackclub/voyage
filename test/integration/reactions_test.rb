# frozen_string_literal: true

require "test_helper"

# Ways this can fail: a swap adds a second row, a second notification or another quest count; an unknown reaction
# raises a 500; a member reacts to their own devlog or comment, or to one on a hidden page; a reaction on a comment
# pays the weekly quest, moves a campaign or shows as a liked devlog; a deleted comment leaves its reactions behind;
# someone other than the author reads who reacted; the feed runs a query per comment.
class ReactionsTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user(username: "bramric")
    @project = create_shipped_project(user: @owner)
    @devlog = create_devlog(@project)
    @fan = create_user(username: "cornifer")
    @commenter = create_user(username: "quirrel")
    @comment = DevlogComment.create!(devlog: @devlog, author: @commenter, body: "Love the ledger.")
    @note = ProfileComment.create!(user: @owner, author: @commenter, body: "Nice page.")
    Notification.delete_all
  end

  test "picking another reaction replaces the first, and the count stays at one" do
    sign_in_as @fan

    post devlog_like_path(@devlog), params: { kind: "yay" }
    post devlog_like_path(@devlog), params: { kind: "heavysob" }, as: :turbo_stream
    assert_response :success
    assert_equal [ "heavysob" ], Like.where(likeable: @devlog).pluck(:kind)
    assert_select "turbo-stream[action=replace][target=?]", dom_id(@devlog, :like)
    assert_includes response.body, "Remove your Heavysob reaction"
    File.write(Rails.root.join("tmp/screenshots/reactions_swap.html"), response.body)

    delete devlog_like_path(@devlog)
    assert_equal 0, Like.count
  end

  test "a like without a kind is a Like, and an unknown kind changes nothing" do
    sign_in_as @fan
    post devlog_like_path(@devlog)
    assert_equal "like", Like.sole.kind

    post devlog_like_path(@devlog), params: { kind: "angry" }
    assert_response :not_found
    assert_equal "like", Like.sole.kind
  end

  test "both kinds of comment take reactions, and their author gets one notification a day" do
    [ [ @comment, devlog_comment_like_path(@comment) ], [ @note, profile_comment_like_path(@note) ] ].each do |comment, path|
      sign_in_as @fan
      post path, params: { kind: "yay" }
      post path, params: { kind: "upvote" }
      sign_in_as @owner
      post path, params: { kind: "like" }

      note = @commenter.notifications.where(subject: comment).sole
      assert_equal "@bramric and 1 other reacted to your comment", note.title
      assert_equal comment.mention_path, note.path
      assert_equal 2, comment.likes.count
    end
  end

  test "a devlog's owner hears about reactions once a day, and a swap adds nothing" do
    sign_in_as @fan
    post devlog_like_path(@devlog), params: { kind: "yay" }
    post devlog_like_path(@devlog), params: { kind: "peefest" }

    note = @owner.notifications.like.sole
    assert_equal "@cornifer reacted to your devlog for #{@project.title}", note.title
  end

  test "nobody reacts to their own devlog or comment" do
    sign_in_as @owner
    post devlog_like_path(@devlog), params: { kind: "yay" }
    sign_in_as @commenter
    post devlog_comment_like_path(@comment), params: { kind: "yay" }
    post profile_comment_like_path(@note), params: { kind: "yay" }

    assert_equal 0, Like.count
  end

  test "comments on a hidden page or by a hidden author can't be reacted to" do
    sign_in_as @fan
    @commenter.update!(suspended_at: Time.current)
    post devlog_comment_like_path(@comment)
    assert_response :not_found
    post profile_comment_like_path(@note)
    assert_response :not_found

    @commenter.update!(suspended_at: nil)
    @owner.update!(suspended_at: Time.current)
    post devlog_comment_like_path(@comment)
    assert_response :not_found
    post profile_comment_like_path(@note)
    assert_response :not_found
    assert_equal 0, Like.count
  end

  test "devlog reactions count once each for the weekly quest, and comment reactions never do" do
    third = DevlogComment.create!(devlog: @devlog, author: @commenter, body: "Another.")
    sign_in_as @fan
    [ @comment, third ].each { |comment| post devlog_comment_like_path(comment) }
    post profile_comment_like_path(@note)
    assert_equal 0, WeeklyQuestCompletion.where(user: @fan).count

    more = %w[hornet zote].map { |name| create_devlog(create_project(user: create_user(username: name))) }
    post devlog_like_path(@devlog), params: { kind: "yay" }
    post devlog_like_path(@devlog), params: { kind: "upvote" }
    post devlog_like_path(more[0]), params: { kind: "peefest" }
    assert_equal 0, WeeklyQuestCompletion.where(user: @fan).count

    post devlog_like_path(more[1]), params: { kind: "heavysob" }
    assert_equal 1, WeeklyQuestCompletion.where(user: @fan, quest_key: "weekly_cheer").count

    delete devlog_comment_like_path(@comment)
    completion = WeeklyQuestCompletion.find_by!(user: @fan, quest_key: "weekly_cheer")
    assert LedgerEntry.live_grant(user: @fan, kind: :weekly_quest, source: completion)
  end

  test "deleting a comment deletes its reactions" do
    sign_in_as @fan
    post devlog_comment_like_path(@comment)
    post profile_comment_like_path(@note)

    sign_in_as @commenter
    delete devlog_comment_path(@devlog, @comment)
    delete profile_comment_path(@note, username: @owner.username)
    assert_equal 0, Like.count
  end

  test "only the author reads who reacted, by reaction, without suspended members" do
    zote = create_user(username: "zote")
    Like.react!(@fan, @comment, "yay")
    Like.react!(@owner, @comment, "heavysob")
    Like.react!(zote, @comment, "yay")
    zote.update!(suspended_at: Time.current)

    sign_in_as @owner
    get devlog_comment_likers_path(@comment)
    assert_response :not_found

    sign_in_as @commenter
    get devlog_comment_likers_path(@comment)
    assert_select "turbo-frame li", count: 2
    assert_select "turbo-frame nav a", count: 3
    assert_select "turbo-frame nav a[aria-current=true]", text: /All\s+2/
    get devlog_comment_likers_path(@comment, kind: "yay")
    assert_select "turbo-frame li", count: 1
    assert_select "turbo-frame li a[href=?]", profile_path("cornifer")
    File.write(Rails.root.join("tmp/screenshots/reactions_likers.html"), response.body)

    get devlog_comment_likers_path(@comment, kind: "nonsense")
    assert_response :not_found
  end

  test "the profile page shows reactions on its comments" do
    Like.react!(@fan, @note, "peefest")
    sign_in_as @fan
    get profile_path(@owner.username)

    assert_select "##{dom_id(@note, :like)}" do
      assert_select "button[aria-label=?]", "Remove your Peefest reaction"
      assert_select ".reactions__total", text: "1"
    end
  end

  test "more comments on the feed don't add queries" do
    sign_in_as @fan
    get feed_path
    few = queries { get feed_path }

    2.times do |i|
      comment = DevlogComment.create!(devlog: @devlog, author: @commenter, body: "Extra #{i}")
      Like.react!(@fan, comment, "yay")
    end
    assert_equal few, queries { get feed_path }
  end

  private

  def queries
    count = 0
    counter = ->(*, payload) { count += 1 if payload[:sql].match?(/FROM "likes"/) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end
end
