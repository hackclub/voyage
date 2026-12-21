# frozen_string_literal: true

# One person's standing for one week. `breakdown` holds the Hackatime seconds per project for the week,
# plus the seconds inside each review's snapshot window once those have been looked up.
class CircuitWeekMember < ApplicationRecord
  include Hours

  STALE_AFTER = 15.minutes

  belongs_to :circuit_week
  belongs_to :user

  scope :counted, -> { where(left_at: nil) }

  def counted? = left_at.nil?

  def left? = left_at.present?

  def logged? = logged_at.present?

  def gold? = approved_at.present?

  def state
    return :left if left?
    return :gold if gold?
    return :blue if logged?

    :grey
  end

  def stale? = refreshed_at.nil? || refreshed_at < STALE_AFTER.ago

  def logged_hours = floored_hours(logged_seconds)

  def approved_hours = hours(approved_seconds)

  def record_hours!(rows, threshold:)
    seconds = rows.sum { |row| row["seconds"].to_i }
    update!(breakdown: rows, logged_seconds: seconds, refreshed_at: Time.current,
            logged_at: seconds >= threshold ? (logged_at || Time.current) : nil)
  end

  def touch_refreshed! = update!(refreshed_at: Time.current)
end
