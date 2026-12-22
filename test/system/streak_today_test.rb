# frozen_string_literal: true

require "application_system_test_case"

# Ways this could go wrong: every page load calls Hackatime instead of only a hover, the tooltip opens off
# the top of the screen, a Hackatime error blanks it, or the fire stays grey beside a time over the minimum.
class StreakTodayTest < ApplicationSystemTestCase
  setup do
    @cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    @user = connected_user(name: "Ada", username: "ada", tour_seen_at: 1.week.ago, created_at: 2.weeks.ago)
    create_project(user: @user, hackatime_names: %w[boat])
    @user.update_columns(streak_days: 10)
    @user.activity_days.create!(on: @user.today - 1, seconds: 2000)
    @day = @user.activity_days.create!(on: @user.today, seconds: 600)
    @stats = stub_hackatime_ai_seconds(849)
  end

  teardown { Rails.cache = @cache }

  test "hovering the streak pulls today's exact time, and only then" do
    sign_in_as @user
    visit shop_path
    assert_selector ".band__chip--streak .streak-fire--pending"
    assert_no_selector "#streak-today"
    sleep 0.5
    assert_not_requested @stats

    find(".band__chip--streak").hover
    assert_selector "#streak-today", text: "14m 9s of 15m tracked today"
    assert_operator page.evaluate_script("document.querySelector('#streak-today').getBoundingClientRect().top"), :>=, 0
    assert_equal 849, @day.reload.seconds
    screenshot "streak-today/pending"
  end

  test "reaching the minimum lights the fire and adds the day without a reload" do
    stub_hackatime_ai_seconds(3725)
    @user.activity_days.create!(on: @user.today - 2, seconds: 2000)
    @user.update_columns(streak_days: 2)
    sign_in_as @user
    visit shop_path

    find(".band__chip--streak").hover
    assert_selector "#streak-today", exact_text: "1h 2m 5s tracked today"
    assert_no_selector ".band__chip--streak .streak-fire--pending"
    assert_selector ".band__chip--streak .tally", text: "3 days"
    screenshot "streak-today/kept"
  end

  test "keyboard focus opens it, and a Hackatime error keeps the last known time" do
    stub_request(:get, %r{/api/v1/users/[^/]+/stats}).to_return(status: 500)
    sign_in_as @user
    visit shop_path

    page.execute_script("document.querySelector('.band__chip--streak').focus()")
    assert_selector "#streak-today", text: "10m of 15m tracked today"
    assert_selector "#streak_today[complete]"
    assert_selector "#streak-today", text: "10m of 15m tracked today"
  end
end
