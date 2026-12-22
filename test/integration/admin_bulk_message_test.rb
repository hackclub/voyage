# frozen_string_literal: true

require "test_helper"

class AdminBulkMessageTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin = create_user(admin: true, name: "Elderbug")
    @unverified = [ create_user(name: "Zote", ysws_eligible: false), create_user(name: "Bretta", ysws_eligible: false) ]
    @verified = create_user(name: "Myla")
    sign_in_as @admin
  end

  test "an admin messages everyone matching a filter, and it is logged" do
    get admin_users_path(filter: "unverified")
    assert_select "summary", text: /Message all 2 people matching this filter/
    assert_select "button", text: "Send to 2 people"
    File.write(Rails.root.join("tmp/screenshots/admin_bulk_message.html"), response.body)

    perform_enqueued_jobs(only: BulkStaffMessageJob) do
      post bulk_message_admin_users_path, params: { filter: "unverified", message: "Verify your ID to order from the shop." }
    end
    assert_redirected_to admin_users_path(filter: "unverified")
    assert_equal "Sending to 2 people.", flash[:notice]

    @unverified.each do |user|
      assert_equal "Verify your ID to order from the shop.", user.notifications.sole.body
    end
    assert_empty @verified.notifications
    logged = AdminAction.find_by!(actor: @admin, action: "users.messaged")
    assert_equal 2, logged.details["recipients"]
  end

  test "an unfiltered list can't be messaged and an empty message is refused" do
    get admin_users_path
    assert_select "summary", text: /Message .* matching this filter/, count: 0

    post bulk_message_admin_users_path, params: { message: "Hello everyone" }
    assert_match(/Filter or search first/, flash[:alert])

    post bulk_message_admin_users_path, params: { filter: "unverified", message: "  " }
    assert_equal "Write a message first.", flash[:alert]
    assert_no_enqueued_jobs only: BulkStaffMessageJob
  end
end
