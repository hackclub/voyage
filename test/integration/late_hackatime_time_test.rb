# frozen_string_literal: true

require "test_helper"

class LateHackatimeTimeTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  # Wednesday, two days after both earlier days of the week were stored with no time.
  def member_with_empty_days
    user = connected_user(time_zone: "Europe/London", hackatime_start_on: Date.new(2026, 12, 9),
                          hackatime_token_expires_at: 2.days.from_now)
    project = create_project(user: user, hackatime_names: %w[boat])
    monday = Quests::Weekly.week_of(user.today)
    ActivityDay.record!(user: user, on: monday, seconds: 0)
    ActivityDay.record!(user: user, on: monday + 1, source: :frozen)
    stub_hackatime_ai_seconds(2.hours.to_i, account: user.hackatime_user_id)
    [ user, project, monday ]
  end

  def assert_week_counted(user, monday)
    assert_equal [ [ 2.hours.to_i, "tracked" ] ] * 3,
                 user.activity_days.where(on: monday..(monday + 2)).order(:on).pluck(:seconds, :source)
    assert WeeklyQuestCompletion.exists?(user: user, quest_key: "weekly_hours", week_of: monday)
  end

  test "the midnight sweep counts time that reached Hackatime after its day was stored" do
    travel_to Time.utc(2026, 12, 16, 0, 5) do
      user, _project, monday = member_with_empty_days

      StreakSweepJob.perform_now

      assert_week_counted(user, monday)
      sign_in_as(user)
      get overview_path
      FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
      File.write(Rails.root.join("tmp/screenshots/late_hackatime_time_overview.html"), response.body)
    end
  end

  test "the sweep after Sunday ends still counts Monday's late time toward that week" do
    travel_to Time.utc(2026, 12, 21, 0, 5) do
      user = connected_user(time_zone: "Europe/London", hackatime_start_on: Date.new(2026, 12, 9),
                            hackatime_token_expires_at: 2.days.from_now)
      create_project(user: user, hackatime_names: %w[boat])
      monday = Date.new(2026, 12, 14)
      ActivityDay.record!(user: user, on: monday, seconds: 0)
      stub_request(:get, %r{/api/v1/users/#{user.hackatime_user_id}/stats})
        .with(query: hash_including("start_date" => "2026-12-14T00:00:00Z"))
        .to_return(status: 200, body: { total_seconds: 5.hours.to_i }.to_json,
                   headers: { "Content-Type" => "application/json" })

      StreakSweepJob.perform_now

      assert_equal 5.hours.to_i, user.activity_days.find_by(on: monday).seconds
      assert WeeklyQuestCompletion.exists?(user: user, quest_key: "weekly_hours", week_of: monday)
    end
  end

  test "posting a devlog counts time that reached Hackatime after its day was stored" do
    travel_to Time.utc(2026, 12, 16, 12) do
      user, project, monday = member_with_empty_days
      sign_in_as(user)

      perform_enqueued_jobs(only: StreaksBackfillJob) do
        post project_devlogs_path(project), params: {
          devlog: { body: "Wired the ledger up to the coins page and fixed an off-by-one in the streak count." }
        }
      end

      assert_week_counted(user, monday)
    end
  end

  test "the evening sweep only asks for today" do
    travel_to Time.utc(2026, 12, 16, 18, 5) do
      user, _project, monday = member_with_empty_days

      StreakSweepJob.perform_now

      assert_equal 0, user.activity_days.find_by(on: monday).seconds
      assert_equal 2.hours.to_i, user.activity_days.find_by(on: user.today).seconds
    end
  end
end
