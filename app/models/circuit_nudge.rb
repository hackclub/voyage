# frozen_string_literal: true

# One member prompting another to log their hours. The unique index allows one per sender and recipient per UTC day.
class CircuitNudge < ApplicationRecord
  include Hours

  belongs_to :circuit
  belongs_to :sender, class_name: "User"
  belongs_to :recipient, class_name: "User"

  scope :sent_today_by, ->(user) { where(sender: user, sent_on: today) }

  def self.today = Time.current.utc.to_date

  def self.next_allowed_at = (today + 1).in_time_zone("UTC")

  # Raises ActiveRecord::RecordNotUnique on a second nudge to the same member that day.
  def self.deliver!(sender:, member:)
    circuit = member.circuit_week.circuit
    nudge = transaction do
      created = create!(circuit: circuit, sender: sender, recipient: member.user, sent_on: today)
      Notification.record!(
        user: member.user, kind: :nudge, subject: circuit, actor: sender,
        title: "#{sender.display_name} nudged you",
        body: "You need #{created.hours_left(member)}h more by Sunday.",
        path: Notification.routes.circuit_path
      )
      created
    end
    Notices.circuit_nudged(nudge, hours_left: nudge.hours_left(member))
    nudge
  end

  def hours_left(member)
    [ hours(Setting.current.circuit_threshold_seconds - member.logged_seconds), 0.1 ].max
  end
end
