# frozen_string_literal: true

require "test_helper"

# Ways this could go wrong: the fire stays grey after today's streak is done, an unknown kind breaks the
# notification list, or the bell menu and the full list disagree about which icon a kind gets.
class StreakAndNotificationIconsTest < ActionDispatch::IntegrationTest
  setup do
    @user = connected_user(name: "Hornet", username: "hornet")
    @user.update!(tour_seen_at: 1.week.ago)
    sign_in_as @user
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
  end

  test "the streak fire is grey until today's streak is done" do
    @user.update!(streak_days: 3)
    get "/home"
    assert_select ".home-row--streak .streak-fire.streak-fire--pending", count: 1
    assert_select ".band__chip--streak .currency-icon.streak-fire--pending", count: 1

    @user.activity_days.create!(on: @user.today, seconds: Setting.current.streak_threshold_seconds)
    get "/home"
    assert_select ".home-row--streak .streak-fire", count: 1
    assert_select ".band__chip--streak .currency-icon", count: 1
    assert_select ".streak-fire--pending", count: 0
    File.write(Rails.root.join("tmp/screenshots/streak_fire.html"), css_select(".home-row--streak").to_html)
  end

  test "each notification shows an icon for its kind in the bell menu and the full list" do
    fan = connected_user(name: "Quirrel", username: "quirrel")
    Notification.record!(user: @user, kind: :like, title: "@quirrel liked your devlog", path: "/feed", actor: fan)
    Notification.record!(user: @user, kind: :streak, title: "Your streak is at risk", path: "/home")
    Notification.record!(user: @user, kind: :follow, title: "@quirrel followed you", path: "/feed", actor: fan)

    get notifications_path
    assert_select "main .alerts__item", count: 3
    assert_select "main .alerts__item .alerts__icon", count: 3
    assert_select "main .alerts__icon--like svg"
    assert_select "main .alerts__icon--follow svg"
    assert_select "main .alerts__icon--streak img"
    File.write(Rails.root.join("tmp/screenshots/notification_icons.html"), css_select("main .alerts").to_html)

    get "/home"
    assert_select ".menu-panel .alerts__icon--like"
  end
end
