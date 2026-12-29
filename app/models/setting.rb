# frozen_string_literal: true

# Exactly one row ever exists: the `singleton` column is always 0 and carries a unique index, so a create race hits the database constraint instead of producing two sources of truth.
class Setting < ApplicationRecord
  SINGLETON = 0
  LAUNCH_STAGES = { "rsvp" => "RSVP only", "live" => "Live" }.freeze

  validates :singleton, inclusion: { in: [ SINGLETON ] }, uniqueness: true
  validates :circuit_threshold_seconds, numericality: { greater_than: 0, only_integer: true }
  validates :map_weather, inclusion: { in: MapWeather::KINDS.map(&:key) }, allow_nil: true
  validates :launch_stage, inclusion: { in: LAUNCH_STAGES.keys }
  validates :slack_drop_daily_allowance, numericality: {
    greater_than_or_equal_to: 0, less_than_or_equal_to: 1_000_000, only_integer: true
  }

  normalizes :map_weather, with: ->(value) { value.presence }
  normalizes :slack_drop_daily_allowance, with: ->(value) { value.to_i }

  after_save -> { Rainbow.create! }, if: -> { saved_change_to_map_weather?(to: "rainbow") }
  after_commit :broadcast_map_weather, if: :saved_change_to_map_weather?
  after_commit -> { MapCursorsChannel.switch(map_cursors_enabled) }, if: :saved_change_to_map_cursors_enabled?
  after_commit -> { Current.settings = nil }

  # Held for one request or job only: Current resets between them, so a change made elsewhere shows up on the next request.
  def self.current
    Current.settings ||= fetch_row
  end

  def self.fetch_row
    find_or_create_by!(singleton: SINGLETON)
  rescue ActiveRecord::RecordNotUnique
    # Lost a create race; the winner's row is there now.
    find_by!(singleton: SINGLETON)
  end
  private_class_method :fetch_row

  def self.submissions_locked? = current.submissions_locked?

  def rsvp_stage? = launch_stage == "rsvp"

  def program_over?(on = Date.current) = program_ends_on.present? && program_ends_on < on

  def self.lock!(message = nil)
    current.update!(submissions_locked: true, locked_message: message.presence)
  end

  def self.unlock!
    current.update!(submissions_locked: false, locked_message: nil)
  end

  def default_locked_message
    locked_message.presence || "Submissions are closed for now. Check back when the next round opens."
  end

  def circuit_threshold_hours = (circuit_threshold_seconds / 3600.0).round(1)

  def circuit_threshold_hours=(value)
    self.circuit_threshold_seconds = (value.to_f * 3600).round
  end

  private

  # The row is already committed; open maps catching up on their next visit beats an error page.
  def broadcast_map_weather
    MapWeatherChannel.broadcast_current
  rescue StandardError => error
    Rails.error.report(error)
  end
end
