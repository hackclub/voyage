# frozen_string_literal: true

require "application_system_test_case"

class WeeklyHoursRefreshTest < ApplicationSystemTestCase
  setup do
    travel_to Time.utc(2026, 12, 23, 12)
    @user = connected_user(name: "Cornifer", time_zone: "UTC", tour_seen_at: 2.days.ago,
                           hackatime_start_on: Date.new(2026, 12, 1))
    create_project(user: @user, hackatime_names: %w[boat])
    ActivityDay.record!(user: @user, on: @user.today, seconds: 3600)
    sign_in_as(@user)
  end

  test "refreshing the weekly hours quest updates this week's days in place, once every ten minutes" do
    stats = stub_hackatime_ai_seconds(4800, account: @user.hackatime_user_id)

    visit overview_path(book: "weekly")
    within "#weekly_quests" do
      assert_text "1 of 5"
      click_button "Refresh"
      assert_text "4 of 5"
    end
    assert_requested stats, times: 3
    screenshot "weekly-hours-refresh"

    stub_hackatime_ai_seconds(6000, account: @user.hackatime_user_id)
    click_button "Refresh"
    assert_text "10 minutes"
    assert_selector "#weekly_quests", text: "4 of 5"
    screenshot "weekly-hours-refresh-limit"

    travel 10.minutes + 1.second
    click_button "Refresh"
    assert_selector "#weekly_quests .quests__task--done .quests__name", text: "Track 5 hours on Hackatime"
    assert_no_button "Refresh"
    assert WeeklyQuestCompletion.exists?(user: @user, quest_key: "weekly_hours")
  end

  test "a Hackatime failure keeps the stored hours and says so" do
    stub_request(:get, %r{/api/v1/users/#{@user.hackatime_user_id}/stats}).to_return(status: 500)

    visit overview_path(book: "weekly")
    click_button "Refresh"

    assert_text "Hackatime didn't respond"
    assert_selector "#weekly_quests", text: "1 of 5"
  end

  test "a rejected Hackatime login asks the member to reconnect and removes the button" do
    stub_request(:get, %r{/api/v1/users/#{@user.hackatime_user_id}/stats}).to_return(status: 401)

    visit overview_path(book: "weekly")
    click_button "Refresh"

    assert_text(/reconnect/i)
    assert_no_button "Refresh"
  end
end
