# frozen_string_literal: true

require "test_helper"

class TodaySyncTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
  end

  teardown { Rails.cache = @cache }

  test "opening the overview pulls today's time once per interval, and the weekly hours quest keeps up all day" do
    travel_to Time.utc(2026, 12, 23, 12)
    user = sign_in_as(create_user(hackatime_access_token: "ht_live", hackatime_user_id: "4242", streak_days: 3))
    create_project(user: user, hackatime_names: %w[boat])

    get overview_path
    assert_match "Nothing tracked yet today", response.body
    assert_enqueued_jobs 1, only: StreakTodaySyncJob

    get overview_path
    assert_enqueued_jobs 1, only: StreakTodaySyncJob

    stub_hackatime_ai_seconds(3600, account: "4242")
    perform_enqueued_jobs(only: StreakTodaySyncJob)
    assert user.activity_days.find_by(on: user.today)&.qualified?

    travel StreakTodaySyncJob::INTERVAL + 1.second
    stub_hackatime_ai_seconds(4 * 3600, account: "4242")
    get overview_path
    assert_no_match "Nothing tracked yet today", response.body
    assert_select ".quests__progress", text: "1 of 5"

    perform_enqueued_jobs(only: StreakTodaySyncJob)
    get overview_path
    assert_select ".quests__progress", text: "4 of 5"

    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/today_sync_overview.html"), response.body)
  end

  test "a member without Hackatime enqueues nothing" do
    sign_in_as(create_user(streak_days: 3))

    get overview_path
    assert_no_enqueued_jobs only: StreakTodaySyncJob
  end

  test "the owner's devlog payout frame refreshes linked time, not a job; visitors get neither" do
    owner = create_user(hackatime_access_token: "ht_live")
    project = create_project(user: owner)

    sign_in_as(create_user)
    get project_path(project)
    assert_select "turbo-frame#devlog_payout", count: 0

    sign_in_as(owner)
    get project_path(project)
    assert_select "turbo-frame#devlog_payout[src]"
    assert_no_enqueued_jobs only: HackatimeRefreshJob
  end
end
