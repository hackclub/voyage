# frozen_string_literal: true

module Streaks
  # `/hours` costs one request per day; never called from a render, since this talks to the network.
  class Backfill
    DEFAULT_LIMIT = 14
    # Today plus seven, so the run just after Sunday ends still covers that week's Monday.
    RECHECK_DAYS = 8

    Result = Data.define(:ok, :error, :days_fetched, :streak_days) do
      def ok? = ok
    end

    def self.call(...) = new(...).call

    def self.project_names(user)
      HackatimeLink.joins(:project).where(projects: { user_id: user.id, deleted_at: nil })
                   .distinct.pluck(:hackatime_project_name)
    end

    # Hackatime's stats answer 0 for date-only bounds, so the member's local day goes as timestamps.
    def self.day_seconds(client, user, projects, date)
      start = Time.find_zone(user.time_zone_or_default).local(date.year, date.month, date.day)
      total = client.stats_seconds(user.hackatime_user_id, projects: projects, start_date: start, end_date: start.end_of_day)
      raise Hackatime::Client::Error, "Hackatime answered without a total for #{date}" if total.nil?

      total
    end

    # `recheck_days` fetches that many recent days again even when stored: a newly linked project
    # adds time to them, and Hackatime can receive a day's time after that day was fetched.
    def initialize(user, limit: DEFAULT_LIMIT, recheck_days: 0)
      @user = user
      @limit = limit
      @recheck_days = recheck_days
    end

    def call
      return failure("Hackatime is not connected") unless @user.hackatime_connected?

      fetched = fetch_missing_days
      Recount.call(@user)

      Result.new(ok: true, error: nil, days_fetched: fetched,
                 streak_days: @user.reload.streak_days)
    rescue Hackatime::Client::Unauthorized => e
      @user.disconnect_hackatime!
      failure(e.message)
    rescue Hackatime::Client::Error => e
      Recount.call(@user)
      failure(e.message)
    end

    private

    def fetch_missing_days
      # With no project filter, Hackatime's stats return the account's total time.
      return 0 if project_names.empty? || @user.hackatime_user_id.blank?

      known = @user.activity_days.pluck(:on).to_set
      known.subtract((@user.today - @recheck_days + 1)..@user.today)
      fetched = 0
      yesterday = @user.today - 1
      # Yesterday recorded while it was still today holds only part of the day.
      day_ended_at = Time.find_zone(@user.time_zone_or_default).local(@user.today.year, @user.today.month, @user.today.day)
      known.delete(yesterday) if @user.activity_days.where(on: yesterday).where(updated_at: ...day_ended_at).exists?

      dates_to_check.each do |date|
        next if known.include?(date) && date != @user.today
        break if fetched >= @limit

        seconds = self.class.day_seconds(client, @user, project_names, date)
        day = ActivityDay.record!(user: @user, on: date, seconds: seconds, source: :tracked)
        day.touch if date == yesterday && !day.saved_changes?
        fetched += 1
      end

      fetched
    end

    def dates_to_check
      start_on = @user.counting_start_on || @user.created_at.to_date
      today = @user.today
      return [] if start_on > today

      (start_on..today).to_a.reverse
    end

    def project_names = @project_names ||= self.class.project_names(@user)

    def client = @client ||= Hackatime::Client.new(@user.hackatime_access_token)

    def failure(message)
      Result.new(ok: false, error: message, days_fetched: 0, streak_days: @user.streak_days)
    end
  end
end
