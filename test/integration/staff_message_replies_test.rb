# frozen_string_literal: true

require "test_helper"

class StaffMessageRepliesTest < ActionDispatch::IntegrationTest
  test "a member answers an admin's message and the admin finds the answer in the replies inbox" do
    admin = create_user(admin: true, name: "Elderbug")
    member = create_user(name: "Zote")

    sign_in_as admin
    post message_admin_user_path(member), params: { message: "Your address is missing a postcode." }
    note = member.notifications.sole
    assert_equal staff_messages_path, note.path

    sign_in_as member
    get staff_messages_path
    assert_select "p", text: "Your address is missing a postcode."
    assert_empty member.staff_messages.from_staff.unread

    post staff_messages_path, params: { message: "   " }
    assert_redirected_to staff_messages_path
    assert_empty member.staff_messages.replies

    post staff_messages_path, params: { message: "x" * (StaffMessage::MAX_LENGTH + 1) }
    assert_empty member.staff_messages.replies

    post staff_messages_path, params: { message: "Fixed it, thanks!\nSorry for the delay." }
    assert_redirected_to staff_messages_path
    reply = member.staff_messages.replies.sole
    assert_equal member, reply.author
    assert_equal "Fixed it, thanks!\nSorry for the delay.", reply.body
    refute reply.read?

    sign_in_as admin
    get admin_staff_messages_path
    assert_select "li p.whitespace-pre-wrap", text: /Fixed it, thanks!/
    assert_select "a[href=?]", admin_user_path(member), text: member.display_name
    assert reply.reload.read?
    File.write(Rails.root.join("tmp/screenshots/staff_message_replies_inbox.html"), response.body)

    sign_in_as member
    get staff_messages_path
    assert_select "p.whitespace-pre-wrap", text: /Fixed it, thanks!/
    File.write(Rails.root.join("tmp/screenshots/staff_message_replies_member.html"), response.body)
  end

  test "an admin responds to a member's reply from the inbox and the member sees it in their thread" do
    admin = create_user(admin: true, name: "Elderbug")
    member = create_user(name: "Zote")
    reply = member.staff_messages.create!(author: member, reply: true, body: "Is my ID check stuck?")

    sign_in_as admin
    post respond_admin_staff_messages_path(user_id: member.id), params: { message: "   " }
    assert_redirected_to admin_staff_messages_path
    assert_empty member.staff_messages.from_staff

    post respond_admin_staff_messages_path(user_id: member.id), params: { message: "Yes, I'll re-run it now." }
    assert_redirected_to admin_staff_messages_path
    assert_equal "Yes, I'll re-run it now.", member.staff_messages.from_staff.sole.body
    assert_equal "Yes, I'll re-run it now.", member.notifications.sole.body
    assert AdminAction.exists?(target: member, action: "user.messaged")

    sign_in_as member
    get staff_messages_path
    assert_select "p.whitespace-pre-wrap", text: "Yes, I'll re-run it now."
  end

  test "each member gets one inbox entry, and a new reply moves that member to the top" do
    admin = create_user(admin: true, name: "Elderbug")
    quiet = create_user(name: "Quiet")
    chatty = create_user(name: "Chatty")
    quiet.staff_messages.create!(author: quiet, reply: true, body: "Quiet's first", created_at: 3.minutes.ago)
    chatty.staff_messages.create!(author: chatty, reply: true, body: "Chatty's first", created_at: 2.minutes.ago)
    quiet.staff_messages.create!(author: quiet, reply: true, body: "Quiet's second", created_at: 1.minute.ago)

    sign_in_as admin
    get admin_staff_messages_path
    entries = css_select("ol > li")
    assert_equal 2, entries.size
    assert_includes entries.first.text, "Quiet's second"
    assert_includes entries.first.text, "Quiet's first"
    assert_equal 1, entries.map { it.css("a").first.text }.count(quiet.display_name)

    chatty.staff_messages.create!(author: chatty, reply: true, body: "Chatty's second")
    get admin_staff_messages_path
    assert_includes css_select("ol > li").first.text, "Chatty's second"
  end

  test "an entry shows the latest five messages of the conversation, both sides, oldest first" do
    admin = create_user(admin: true, name: "Elderbug")
    member = create_user(name: "Zote")
    member.staff_messages.create!(author: admin, body: "Old staff note", created_at: 10.minutes.ago)
    %w[one two three four five six].each_with_index do |word, i|
      member.staff_messages.create!(author: member, reply: true, body: "Reply #{word}", created_at: (9 - i).minutes.ago)
    end
    member.staff_messages.create!(author: admin, body: "Staff answer", created_at: 1.minute.ago)

    sign_in_as admin
    get admin_staff_messages_path
    bodies = css_select("ol > li p.whitespace-pre-wrap").map { it.text.strip }
    assert_equal [ "Reply three", "Reply four", "Reply five", "Reply six", "Staff answer" ], bodies
    assert_select "ol > li", text: /\+ 3 older messages/
  end

  test "the backfill copies pre-existing staff notifications into the messages page once" do
    require Rails.root.join("db/migrate/20261222130000_backfill_staff_messages").to_s
    member = create_user(name: "Zote")
    project = create_project(user: member)
    old_at = 3.days.ago.change(usec: 0)
    member.notifications.create!(kind: :message, title: "Elderbug sent you a message", body: "Old staff note.",
                                 path: "/notifications", read_at: old_at, created_at: old_at)
    member.notifications.create!(kind: :message, title: "A reviewer sent you a message", body: "About your project.",
                                 path: "/projects/x", subject: project)

    BackfillStaffMessages.new.up
    BackfillStaffMessages.new.up

    copied = member.staff_messages.sole
    assert_equal "Old staff note.", copied.body
    assert_nil copied.author
    refute copied.reply?
    assert_equal old_at, copied.read_at
    assert_equal old_at, copied.created_at

    sign_in_as member
    get staff_messages_path
    assert_select "p.whitespace-pre-wrap", text: "Old staff note."
  end

  test "an admin who messages themselves still gets the bell notification and the messages page entry" do
    admin = create_user(admin: true, name: "Elderbug")

    sign_in_as admin
    post message_admin_user_path(admin), params: { message: "Testing my own inbox." }

    assert_equal "Testing my own inbox.", admin.notifications.sole.body
    assert_equal "Testing my own inbox.", admin.staff_messages.from_staff.sole.body
  end

  test "a reply is refused for a signed-out visitor and the inbox stays staff-only" do
    member = create_user(name: "Zote")

    post staff_messages_path, params: { message: "Hello?" }
    assert_response :redirect
    assert_empty StaffMessage.all

    sign_in_as member
    get admin_staff_messages_path
    assert_response :not_found
  end
end
