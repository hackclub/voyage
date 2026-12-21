# frozen_string_literal: true

# One Monday-to-Sunday (UTC) run for a circuit. `coins_per_member` is no longer read; payouts come from TIERS.
class CircuitWeek < ApplicationRecord
  belongs_to :circuit
  has_many :members, class_name: "CircuitWeekMember", dependent: :destroy

  enum :status, { open: 0, pending: 1, completed: 2, missed: 3 }, validate: true

  # Uniqueness is left to the unique index: a model validation would raise RecordInvalid
  # before create_or_find_by! in Circuit#current_week! could fall back to the find.
  validates :starts_on, presence: true

  scope :ended, -> { where.not(status: :open) }
  scope :newest_first, -> { order(starts_on: :desc) }
  scope :oldest_first, -> { order(:starts_on) }

  def self.monday_of(time = Time.current) = time.utc.to_date.beginning_of_week(:monday)

  def self.current_starts_on = monday_of

  def self.current_ends_at = (monday_of + 7).in_time_zone("UTC")

  def self.days_left_now = (current_ends_at - Time.current).fdiv(1.day).ceil

  def starts_at = starts_on.in_time_zone("UTC").beginning_of_day

  # Exclusive: the first second of the next Monday.
  def ends_at = starts_at + 7.days

  def ended_on = starts_on + 6

  def ended? = ends_at <= Time.current

  def current? = starts_on == self.class.current_starts_on

  def days_left = [ (ends_at - Time.current).fdiv(1.day).ceil, 0 ].max

  def counted_members = members.counted.includes(user: { avatar_attachment: :blob }).order(:id)

  # Coins each member gets, by the circuit's total approved hours for the week.
  TIERS = { 100.hours => 10, 50.hours => 6, 0 => 3 }.freeze

  def self.coins_for(approved_seconds) = TIERS.find { |seconds, _| approved_seconds >= seconds }.last

  def approved_seconds_total = members.select(&:counted?).sum(&:approved_seconds)

  def payout_each = self.class.coins_for(approved_seconds_total)

  # Approved seconds are only written once the week has ended, so an open week's progress uses logged time.
  def logged_seconds_total = members.select(&:counted?).sum(&:logged_seconds)

  def self.next_tier(seconds) = TIERS.keys.select { |tier| tier > seconds }.min

  def settled? = settled_at.present?

  def label = "Week of #{starts_on.strftime('%-d %b')}"

  def label_in_sentence = "week of #{starts_on.strftime('%-d %b')}"
end
