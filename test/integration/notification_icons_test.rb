# frozen_string_literal: true

require "test_helper"

class NotificationIconsTest < ActionDispatch::IntegrationTest
  test "notification icons have a size in the menu and notification list" do
    member = create_user
    sign_in_as member
    Notification.kinds.each_key do |kind|
      title = kind == "message" ? "Message 💬" : "#{kind} notice"
      member.notifications.create!(kind: kind, title: title, path: "/home")
    end

    [ overview_path, notifications_path ].each do |path|
      get path
      assert_response :success
      assert_select ".menu-panel .alerts__icon > [width='18'][height='18']", count: Notification.kinds.size
      assert_select ".menu-panel .alerts__title", text: "Message 💬"
      assert_select "#main .alerts__icon > [width='18'][height='18']", count: Notification.kinds.size if path == notifications_path
    end
  end
end
