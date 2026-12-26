# frozen_string_literal: true

require "application_system_test_case"

# Runs at the real time: the countdown compares the server's time with the browser's clock.
class WeeklyHoursRefreshTest < ApplicationSystemTestCase
  setup do
    Rails.application.config.rate_limit_store.clear
    @user = connected_user(name: "Cornifer", time_zone: "UTC", tour_seen_at: 2.days.ago,
                           hackatime_start_on: 1.month.ago.to_date)
    create_project(user: @user, hackatime_names: %w[boat])
    ActivityDay.record!(user: @user, on: @user.today, seconds: 1800)
    sign_in_as(@user)
  end

  test "refreshing updates this week's days in place, then counts down to the next refresh" do
    stats = stub_week_total(4.hours + 50.minutes)

    visit overview_path(book: "weekly")
    assert_progress "30m of 5h"
    screenshot "weekly-hours-refresh-before"

    click_button "Refresh"
    assert_progress "4h 50m of 5h"
    assert_selector "#weekly_quests button:disabled", text: /\ARefresh in (10|9)m\z/
    assert_requested stats, times: @user.today.cwday
    screenshot "weekly-hours-refresh"

    page.current_window.resize_to(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    execute_script("document.cookie = 'theme=dark; path=/'")
    visit overview_path(book: "weekly")
    assert_button "Refresh in", disabled: true
    find("#weekly_quests button", text: "Refresh in").scroll_to(:center)
    screenshot "weekly-hours-refresh-mobile-dark"
    page.current_window.resize_to(1400, 1100)
    execute_script("document.cookie = 'theme=; path=/; max-age=0'")

    Rails.application.config.rate_limit_store.clear
    stub_week_total(5.hours)
    visit overview_path(book: "weekly")
    click_button "Refresh"
    assert_selector "#weekly_quests .quests__task--done .quests__name", text: "Track 5 hours on Hackatime"
    assert_no_button "Refresh"
    assert WeeklyQuestCompletion.exists?(user: @user, quest_key: "weekly_hours")
  end

  test "a second tab is refused inside ten minutes and gets the countdown" do
    visit overview_path(book: "weekly")
    assert_button "Refresh"
    Quests::HoursRefresh.claim!(@user)

    click_button "Refresh"

    assert_text "You can refresh again once 10 minutes have passed."
    assert_button "Refresh in", disabled: true
    assert_not_requested :get, %r{/stats}
  end

  test "a Hackatime failure keeps the stored hours and says so" do
    stub_request(:get, %r{/api/v1/users/#{@user.hackatime_user_id}/stats}).to_return(status: 500)

    visit overview_path(book: "weekly")
    click_button "Refresh"

    assert_text "Hackatime didn't respond"
    assert_progress "30m of 5h"
  end

  test "a rejected Hackatime login asks the member to reconnect and removes the button" do
    stub_request(:get, %r{/api/v1/users/#{@user.hackatime_user_id}/stats}).to_return(status: 401)

    visit overview_path(book: "weekly")
    click_button "Refresh"

    assert_text(/reconnect/i)
    assert_no_button "Refresh"
  end

  private

  # Hackatime is asked once for each day since Monday, so the total is split across them and rounded up.
  def stub_week_total(total)
    stub_hackatime_ai_seconds((total.to_f / @user.today.cwday).ceil, account: @user.hackatime_user_id)
  end

  def assert_progress(text) = assert_selector("#weekly_quests .quests__progress", text: text)
end
