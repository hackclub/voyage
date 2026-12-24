# frozen_string_literal: true

namespace :streaks do
  desc "Rewrite recent streak days with time on linked projects only: rails streaks:refetch_project_time[14]"
  task :refetch_project_time, [ :days ] => :environment do |_, args|
    days = Integer(args[:days] || 14)
    users = User.where.not(hackatime_access_token: nil)
                .where(id: ActivityDay.where(on: (Date.current - days - 1)..).select(:user_id))
    done = failed = 0

    users.find_each do |user|
      Streaks::Refetch.call(user, days: days) ? done += 1 : failed += 1
    rescue StandardError => e
      failed += 1
      Rails.logger.warn("[streaks] refetch raised for user #{user.id}: #{e.message}")
    end

    # Recounted here so the hourly sweep doesn't send "streak ended" for days that stopped counting under the new rule.
    recounted = 0
    User.where("streak_days > 0").find_each do |user|
      Streaks::Recount.call(user)
      recounted += 1
    rescue StandardError => e
      Rails.logger.warn("[streaks] recount raised for user #{user.id}: #{e.message}")
    end

    puts "refetched #{done} members, #{failed} failed, recounted #{recounted}"
  end

  desc "Top every member up to the maximum number of streak freezes, for days missed from today on"
  task award_freezes: :environment do
    awarded = unchanged = failed = 0

    User.find_each do |user|
      Streaks::AwardFreezes.call(user).positive? ? awarded += 1 : unchanged += 1
    rescue StandardError => e
      failed += 1
      Rails.logger.warn("[streaks] freeze award raised for user #{user.id}: #{e.message}")
    end

    puts "awarded #{awarded} members, #{unchanged} already had the maximum, #{failed} failed"
  end
end
