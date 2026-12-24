# frozen_string_literal: true

require "test_helper"

class StreakTest < ActiveSupport::TestCase
  setup do
    @user = create_user
    Setting.current.update!(default_hackatime_start_on: nil)
  end

  def worked(days_ago, seconds: 2.hours.to_i)
    ActivityDay.record!(user: @user, on: @user.today - days_ago, seconds: seconds)
  end

  def recount = Streaks::Recount.call(@user)
  def award = Streaks::AwardFreezes.call(@user)

  test "ten hours is worth exactly what fifteen minutes is worth" do
    long = create_user
    short = create_user
    ActivityDay.record!(user: long, on: long.today, seconds: 10.hours.to_i)
    ActivityDay.record!(user: short, on: short.today, seconds: 16.minutes.to_i)

    assert_equal Streaks::Recount.call(long), Streaks::Recount.call(short)
  end

  test "a day under the threshold does not count" do
    worked(0, seconds: 5.minutes.to_i)

    assert_equal 0, recount
  end

  test "lowering the threshold re-qualifies days that already happened" do
    worked(0, seconds: 5.minutes.to_i)
    worked(1, seconds: 5.minutes.to_i)

    assert_equal 0, recount

    Setting.current.update!(streak_threshold_seconds: 60)

    assert_equal 2, recount, "the seconds were kept, so the days come back"
  end

  test "a quiet today does not break a run" do
    (1..3).each { |n| worked(n) }

    assert_equal 3, recount, "the day is not over yet"
  end

  test "a gap ends the run once the freezes are gone" do
    worked(0)
    worked(1)
    worked(5)

    assert_equal 2, recount
  end

  test "the longest run is kept after the current one ends" do
    (1..4).each { |n| worked(n) }

    assert_equal 4, recount

    @user.activity_days.destroy_all
    worked(0)

    assert_equal 1, recount
    assert_equal 4, @user.reload.longest_streak_days
  end

  test "a freeze accrues per week and is capped at two" do
    (0..30).each { |n| worked(n) }
    recount

    assert_equal Streaks::Recount::MAX_FREEZES, @user.reload.streak_freezes
  end

  test "a freeze is spent automatically on a missed day" do
    (0..13).each { |n| worked(n) unless n == 3 }
    before = @user.streak_freezes

    assert_equal 14, recount, "the missed day is bridged, not skipped"
    assert @user.reload.streak_freezes < Streaks::Recount::MAX_FREEZES + before
    assert ActivityDay.find_by(user: @user, on: @user.today - 3).day_frozen?,
           "the spend has to be a row somebody can point at"
  end

  test "spending a freeze is recorded once, however often this runs" do
    (0..13).each { |n| worked(n) unless n == 3 }

    3.times { recount }

    assert_equal 1, @user.activity_days.day_frozen.count
    assert_equal 14, @user.reload.streak_days
  end

  test "a freeze is recorded on a missed day that Hackatime already reported as zero" do
    (0..13).each { |n| worked(n, seconds: n == 3 ? 0 : 2.hours.to_i) }

    3.times { recount }

    assert ActivityDay.find_by(user: @user, on: @user.today - 3).day_frozen?
    assert_equal 1, @user.activity_days.day_frozen.count
  end

  test "a long run keeps going across missed days in different weeks once each freeze is recorded" do
    misses = [ 10, 24, 31 ]
    (0..40).each { |n| worked(n, seconds: misses.include?(n) ? 0 : 2.hours.to_i) }

    recount

    assert_equal 41, recount, "the first recount records two freezes, leaving room for the third"
    assert_equal 3, @user.activity_days.day_frozen.count
  end

  test "lowering the threshold turns a frozen day with some seconds back into a worked day" do
    (0..6).each { |n| worked(n, seconds: n == 3 ? 10.minutes.to_i : 2.hours.to_i) }
    recount
    assert ActivityDay.find_by(user: @user, on: @user.today - 3).day_frozen?

    Setting.current.update!(streak_threshold_seconds: 5.minutes.to_i)

    assert_equal 7, recount
    weeks = (0..6).map { (@user.today - it).strftime("%G-%V") }.uniq.size
    assert_equal weeks.clamp(0, Streaks::Recount::MAX_FREEZES), @user.reload.streak_freezes,
                 "the freeze on that day is no longer spent"
  end

  test "real work found later replaces a spent freeze" do
    (0..13).each { |n| worked(n) unless n == 3 }
    recount

    worked(3)

    assert ActivityDay.find_by(user: @user, on: @user.today - 3).day_tracked?
  end

  test "a freeze is never spent on a gap with nothing behind it" do
    (0..13).each { |n| worked(n) }
    recount
    @user.reload

    assert_equal 14, @user.streak_days
    assert_equal 0, @user.activity_days.day_frozen.count
  end

  test "a run cannot be bought outright with freezes" do
    (0..20).each { |n| worked(n) if n.even? }
    recount

    assert_operator @user.reload.streak_days, :<=, 5,
                    "two freezes bridge two gaps, not every other day forever"
  end

  test "onboarding, creating and shipping a project do not qualify the day" do
    LedgerEntry.grant!(user: @user, kind: :onboarding_completed)
    create_project(user: @user).ship!(actor: @user)

    assert_equal 0, @user.activity_days.count
    assert_equal 0, recount
  end

  test "a day recorded from site activity counts only if it also has tracked time" do
    ActivityDay.record!(user: @user, on: @user.today - 1, source: :act)
    assert_equal 0, recount

    ActivityDay.record!(user: @user, on: @user.today - 1, seconds: 2.hours.to_i)
    assert_equal 1, recount
  end

  test "a freeze day with no worked day before it does not hold a streak" do
    ActivityDay.record!(user: @user, on: @user.today - 2, source: :act)
    ActivityDay.record!(user: @user, on: @user.today - 1, source: :frozen)

    assert_equal 0, recount
  end

  test "a freeze day with no worked day before it does not use up a freeze earned later" do
    ActivityDay.record!(user: @user, on: @user.today - 5, source: :act)
    ActivityDay.record!(user: @user, on: @user.today - 4, source: :frozen)
    worked(0)

    assert_equal 1, recount
    assert_equal 1, @user.reload.streak_freezes
  end

  test "a freeze day after a site-activity day stays unspent when older work exists" do
    worked(9)
    ActivityDay.record!(user: @user, on: @user.today - 5, source: :act)
    ActivityDay.record!(user: @user, on: @user.today - 4, source: :frozen)
    worked(0)
    recount

    weeks = [ 0, 9 ].map { (@user.today - it).strftime("%G-%V") }.uniq.size
    assert_equal weeks, @user.reload.streak_freezes
  end

  test "a freeze day stays spent when a site-activity day separates it from a worked day" do
    travel_to Time.utc(2026, 12, 15, 12) do
      worked(3)
      ActivityDay.record!(user: @user, on: @user.today - 2, source: :act)
      ActivityDay.record!(user: @user, on: @user.today - 1, source: :frozen)
      worked(0)

      assert_equal 4, recount
      assert_equal 0, @user.reload.streak_freezes
    end
  end

  test "two missed days in a row after a worked day both stay spent" do
    (0..13).each { |n| worked(n) unless [ 3, 4 ].include?(n) }

    2.times { recount }

    weeks = ((0..13).to_a - [ 3, 4 ]).map { (@user.today - it).strftime("%G-%V") }.uniq.size
    assert_equal 14, @user.reload.streak_days
    assert_equal 2, @user.activity_days.day_frozen.count
    assert_equal (weeks - 2).clamp(0, Streaks::Recount::MAX_FREEZES), @user.streak_freezes
  end

  test "a week of days under the threshold earns no freeze" do
    (0..6).each { |n| worked(n, seconds: 0) }
    recount

    assert_equal 0, @user.reload.streak_freezes
  end

  test "a run never reaches back past the counting start date" do
    (0..9).each { |n| worked(n) }
    @user.update!(hackatime_start_on: @user.today - 4)

    assert_equal 5, recount
  end

  test "a day is the participant's own, not the server's" do
    @user.update!(time_zone: "Pacific/Kiritimati")
    other = create_user(time_zone: "Pacific/Niue")

    travel_to Time.utc(2026, 6, 1, 10, 30) do
      assert_equal 2, (@user.today - other.today).to_i
    end

    assert_equal "UTC", create_user.time_zone_or_default
  end

  test "the recount is idempotent" do
    (0..5).each { |n| worked(n) }

    assert_equal recount, recount
    assert_equal 6, @user.reload.streak_days
  end

  test "an award tops up to two freezes without reviving a streak that already ended" do
    travel_to Time.utc(2026, 12, 25, 12) do
      [ 0, 1, 4 ].each { |n| worked(n) }
      assert_equal 2, recount
      assert_equal 1, @user.reload.streak_freezes

      award
      recount

      assert_equal 2, @user.reload.streak_days
      assert_equal 2, @user.streak_freezes
      assert_equal 0, @user.activity_days.day_frozen.count
    end
  end

  test "an awarded freeze covers a day missed after the award and is not refilled once spent" do
    travel_to Time.utc(2026, 12, 21, 12) do
      worked(0)
      award
      assert_equal 2, @user.reload.streak_freezes
    end

    travel_to Time.utc(2026, 12, 24, 12) do
      worked(0)
      2.times { assert_equal 4, recount }
      assert_equal 0, @user.reload.streak_freezes
    end

    travel_to Time.utc(2026, 12, 26, 12) do
      worked(0)
      assert_equal 1, recount
      assert_equal 0, @user.reload.streak_freezes
    end
  end

  test "an award reaches two freezes when more were spent than earned" do
    travel_to Time.utc(2026, 12, 25, 12) do
      worked(4)
      (1..3).each { |n| ActivityDay.record!(user: @user, on: @user.today - n, source: :frozen) }

      award

      assert_equal 2, @user.reload.streak_freezes
    end
  end

  test "an award gives nothing to a member who already has two freezes" do
    (0..13).each { |n| worked(n) }

    award

    assert_equal 2, @user.reload.streak_freezes
    assert_equal 0, @user.streak_freezes_awarded
    assert_nil @user.streak_freezes_awarded_on
  end

  test "running the award twice gives a member with no activity two freezes" do
    2.times { award }

    assert_equal 2, @user.reload.streak_freezes
    assert_equal 2, @user.streak_freezes_awarded
    assert_equal 0, @user.streak_days
    assert_equal 0, @user.activity_days.count
  end
end
