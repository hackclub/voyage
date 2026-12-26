# frozen_string_literal: true

# A small group that keeps a shared weekly streak: everyone logs the threshold hours, everyone's
# hours get approved, everyone gets paid. Weeks run Monday to Sunday in UTC.
class Circuit < ApplicationRecord
  class Refused < StandardError; end

  MIN_SIZE = 2
  MAX_SIZE = 5
  STREAK_GEM_WEEKS = 3
  INACTIVE_WEEKS = 2
  # No 0/O or 1/I, since the code is read out loud and typed in.
  CODE_ALPHABET = %w[A B C D E F G H J K L M N P Q R S T U V W X Y Z 2 3 4 5 6 7 8 9].freeze
  CODE_LENGTH = 6

  has_many :memberships, class_name: "CircuitMembership", dependent: :destroy
  has_many :active_memberships, -> { active.order(:joined_at) }, class_name: "CircuitMembership",
           inverse_of: :circuit
  has_many :members, through: :active_memberships, source: :user
  has_many :invitations, class_name: "CircuitInvitation", dependent: :destroy
  has_many :weeks, class_name: "CircuitWeek", dependent: :destroy
  has_many :nudges, class_name: "CircuitNudge", dependent: :delete_all

  validates :name, presence: true, length: { maximum: 60 }
  validates :join_code, presence: true, uniqueness: true

  before_validation :assign_join_code, on: :create

  scope :active, -> { where(dissolved_at: nil) }

  # Pending weeks since the last missed one: everyone logged the hours, but not all of them are approved yet.
  BLUE_WEEKS_SQL = <<~SQL.squish.freeze
    (SELECT COUNT(*) FROM circuit_weeks blue
     WHERE blue.circuit_id = circuits.id AND blue.status = #{CircuitWeek.statuses[:pending]}
       AND blue.starts_on > COALESCE((SELECT MAX(missed.starts_on) FROM circuit_weeks missed
                                      WHERE missed.circuit_id = circuits.id
                                        AND missed.status = #{CircuitWeek.statuses[:missed]}), '-infinity'))
  SQL

  scope :with_blue_weeks, -> { select("circuits.*", "#{BLUE_WEEKS_SQL} AS blue_weeks") }
  scope :by_streak, -> {
    order(current_streak: :desc).order(Arel.sql("#{BLUE_WEEKS_SQL} DESC"))
                                .order(best_streak: :desc, completed_weeks_count: :desc, id: :asc)
  }

  def self.normalize_code(code) = code.to_s.strip.upcase.delete("- ")

  def self.round_over?(setting = Setting.current) = setting.program_over?

  # The mid-week warning shared by the invite form, the join screen and the flash.
  def self.needed_line(days_left, setting = Setting.current)
    "You'll need #{setting.circuit_threshold_hours}h by Sunday, #{days_left} #{'day'.pluralize(days_left)} left this week."
  end

  def self.ineligible_reason(user)
    return "You're over 18, so you can't join or start a circuit." if user.aged_out?

    "Your account is suspended, so you can't join or start a circuit."
  end

  def self.form!(user, name:)
    raise Refused, "The round has ended, so circuits are closed." if round_over?
    raise Refused, ineligible_reason(user) unless user.can_earn?
    raise Refused, "Connect Hackatime first: a circuit counts your tracked hours." unless user.hackatime_connected?
    raise Refused, "You're already in a circuit. Leave it before starting another." if user.circuit

    transaction do
      circuit = create!(name: name)
      circuit.memberships.create!(user: user, joined_at: Time.current)
      circuit
    end
  rescue ActiveRecord::RecordNotUnique
    raise Refused, "You're already in a circuit. Leave it before starting another."
  end

  def self.join_by_code!(user, code)
    circuit = active.find_by(join_code: normalize_code(code))
    raise Refused, "No circuit has that code. Check it with whoever gave it to you." if circuit.nil?

    circuit.admit!(user)
    circuit
  end

  def forming? = active_memberships.size < MIN_SIZE

  def full? = active_memberships.size >= MAX_SIZE

  def dissolved? = dissolved_at.present?

  def member?(user) = user.present? && active_memberships.any? { |m| m.user_id == user.id }

  def sole_member?(user) = member?(user) && active_memberships.size == 1

  def seats_left = [ MAX_SIZE - active_memberships.size, 0 ].max

  def admit!(user)
    raise Refused, "This circuit has dissolved." if dissolved?
    raise Refused, "The round has ended, so circuits are closed." if self.class.round_over?
    raise Refused, self.class.ineligible_reason(user) unless user.can_earn?
    raise Refused, "Connect Hackatime first: a circuit counts your tracked hours." unless user.hackatime_connected?
    raise Refused, "You're already in a circuit. Leave it before joining another." if user.circuit
    raise Refused, "This circuit is full: #{MAX_SIZE} is the most it holds." if full?

    transaction do
      # Serialises joins so two at once can't both pass the seat check.
      lock!
      active_memberships.reset
      raise Refused, "This circuit is full: #{MAX_SIZE} is the most it holds." if full?

      memberships.create!(user: user, joined_at: Time.current)
      active_memberships.reset
      # Joining mid-week counts straight away, so the new member gets a row on this week.
      current_week!
    end
  rescue ActiveRecord::RecordNotUnique
    raise Refused, "You're already in a circuit. Leave it before joining another."
  end

  # The leaver keeps every week they already turned gold in and drops out of the rest, so a week
  # waiting on their review no longer holds up the others.
  def leave!(user)
    return false unless active_memberships.exists?(user: user)

    dropped = []
    transaction do
      membership = active_memberships.find_by(user: user)
      return false if membership.nil?

      now = Time.current
      membership.update!(left_at: now)
      weeks.where(status: [ :open, :pending ]).find_each do |week|
        row = week.members.counted.find_by(user: user)
        next if row.nil? || (week.pending? && row.gold?)

        row.update!(left_at: now)
        dropped << week if week.pending?
      end
      active_memberships.reset

      if forming?
        # Back to forming: the running week has too few people left to count. An ended week the sweep
        # hasn't closed yet is kept for the tick, which scores or discards it with its Hackatime calls off the request.
        weeks.open.reject(&:ended?).each(&:destroy!)
        if active_memberships.empty?
          weeks.open.destroy_all
          update!(dissolved_at: now)
          invitations.pending.update_all(status: :cancelled, updated_at: now)
        end
      end
    end
    dropped.each { |week| Circuits::Settle.call(week) }
    Circuits::Tick.queue(self) unless dissolved?
    true
  end

  # Active members counted in each of the last INACTIVE_WEEKS ended weeks with no hours logged in any of them or this week.
  def inactive_member_ids
    starts = (1..INACTIVE_WEEKS).map { |n| CircuitWeek.current_starts_on - (7 * n) }
    ids = CircuitWeekMember.counted.joins(:circuit_week).merge(CircuitWeek.ended)
                           .where(circuit_weeks: { circuit_id: id, starts_on: starts })
                           .group(:user_id).having("COUNT(*) = ? AND SUM(logged_seconds) = 0", INACTIVE_WEEKS)
                           .pluck(:user_id)
    back_this_week = current_week&.members&.where("logged_seconds > 0")&.pluck(:user_id) || []
    (ids - back_this_week) & active_memberships.map(&:user_id)
  end

  def remove!(user, by:)
    unless user && member?(by) && user != by && inactive_member_ids.include?(user.id)
      raise Refused, "You can't remove that member."
    end
    return false unless leave!(user)

    Notification.record!(user: user, kind: :circuit, subject: self, actor: by,
                         title: "#{by.display_name} removed you from #{name}",
                         body: "You logged no hours in the last #{INACTIVE_WEEKS} weeks.",
                         path: Notification.routes.circuit_path)
    true
  end

  # The week the clock is on right now, created on the first read after Monday.
  def current_week!(now = Time.current)
    return nil if forming? || dissolved? || self.class.round_over?

    monday = CircuitWeek.monday_of(now)
    # create_or_find_by! uses a savepoint, so a lost race inside a caller's transaction still recovers.
    week = weeks.create_or_find_by!(starts_on: monday)
    active_ids = active_memberships.pluck(:user_id)
    missing = active_ids - week.members.pluck(:user_id)
    week.members.insert_all(missing.map { |user_id| { user_id: user_id } }) if missing.any?
    # Someone who left and rejoined this week counts on it again.
    week.members.where(user_id: active_ids).where.not(left_at: nil).update_all(left_at: nil) if week.open?
    week
  end

  def current_week = weeks.find_by(starts_on: CircuitWeek.current_starts_on)

  def pending_weeks_count = weeks.pending.count

  def streak_label
    pending = pending_weeks_count
    pending.positive? ? "#{current_streak} (+#{pending} pending)" : current_streak.to_s
  end

  # Counted back from the latest ended week: completed weeks add one, pending weeks are skipped,
  # a missed week is where it stops. The streak belongs to the circuit, so member changes don't reset it.
  def recount_streak!
    streak = 0
    weeks.ended.newest_first.each do |week|
      next if week.pending?
      break if week.missed?

      streak += 1
    end

    update!(current_streak: streak, best_streak: [ best_streak, streak ].max,
            completed_weeks_count: weeks.completed.count)
  end

  private

  def assign_join_code
    return if join_code.present?

    self.join_code = loop do
      code = Array.new(CODE_LENGTH) { CODE_ALPHABET.sample }.join
      break code unless Circuit.exists?(join_code: code)
    end
  end
end
