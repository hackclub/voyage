# frozen_string_literal: true

# A member's events, synced to Airtable so a Loops workflow can email about each. Airtable has one set of columns
# per kind, so the events of a kind are shown one at a time. Recorded whatever the member's Slack settings are,
# since the email doesn't depend on them.
class LoopsEvent < ApplicationRecord
  belongs_to :user

  # Email Tools can take 5 minutes to copy a row to Loops, so the next event of a kind waits this long.
  GAP = 10.minutes
  MAX_AGE = 6.hours
  INSERT_ATTEMPTS = 60

  scope :waiting, -> { where(pushed_at: nil) }
  scope :expired, -> { waiting.where(occurred_at: ...MAX_AGE.ago) }

  # Loops property names for each email's ID, name and optional detail. Each email reads only its own
  # properties, so two different events in one sync can't mix their values.
  FIELDS = {
    "order_placed" => %w[voyagePlacedOrderId voyagePlacedItem],
    "project_approved" => %w[voyageApprovedProjectId voyageApprovedProjectTitle],
    "project_rejected" => %w[voyageRejectedProjectId voyageRejectedProjectTitle],
    "order_shipped" => %w[voyageShippedOrderId voyageShippedItem],
    "order_problem" => %w[voyageProblemOrderId voyageProblemItem],
    "coins_removed" => %w[voyageCoinsRemovedProjectId voyageCoinsRemovedProjectTitle voyageCoinsRemovedReason],
    "circuit_invited" => %w[voyageInvitedCircuitId voyageInvitedCircuitName voyageCircuitInviter]
  }.freeze
  KEYS = FIELDS.keys.freeze

  REASONS = {
    permanently_rejected: "%{title} was permanently rejected: %{note}",
    approval_reversed: "Staff reversed the approval of %{title}.",
    approval_reversed_with_note: "Staff reversed the approval of %{title}: %{note}"
  }.freeze

  # Loops caps a property value at 500 characters.
  MAX_VALUE = 450

  def self.timestamp_property(key) = "voyage#{key.camelize}"

  def self.properties = FIELDS.values.flatten

  def self.record!(user, key, id:, name:, detail: nil)
    key = key.to_s
    id_field, name_field, detail_field = FIELDS.fetch(key) { raise ArgumentError, "unknown Loops event #{key}" }
    raise ArgumentError, "#{key} takes no detail" if detail && detail_field.nil?

    data = { id_field => id.to_s, name_field => name.to_s.truncate(MAX_VALUE) }
    data[detail_field] = detail.to_s.truncate(MAX_VALUE) if detail_field
    insert_at_free_second(user, key, data)

    recent = where(user_id: user.id, key: key, pushed_at: GAP.ago..).maximum(:pushed_at)
    AirtableSyncJob.set(wait_until: recent + GAP).perform_later(user_ids: [ user.id ]) if recent
    AirtableSyncJob.perform_later(user_ids: [ user.id ])
  end

  # Picks, from one member's events, the event each kind's columns show. A waiting event replaces the last
  # pushed one only after GAP, and never for a suspended member, whose timestamps are blank.
  def self.shown(events, promote: true)
    events.group_by(&:key).filter_map do |_key, of_kind|
      pushed, waiting = of_kind.partition(&:pushed_at)
      last = pushed.max_by(&:pushed_at)
      next last unless promote && (last.nil? || last.pushed_at <= GAP.ago)

      waiting.select { |event| event.occurred_at >= MAX_AGE.ago }.min_by(&:occurred_at) || last
    end
  end

  # Takes the events one push showed, at most one per kind, and deletes the pushed event each one replaced.
  def self.mark_pushed(events)
    return if events.empty?

    where(id: events.map(&:id)).update_all(pushed_at: Time.current)
    events.each do |event|
      where(user_id: event.user_id, key: event.key).where.not(pushed_at: nil).where.not(id: event.id).delete_all
    end
  end

  # Loops starts a workflow when the timestamp changes, and the column holds whole seconds, so two events
  # of a kind can't share a second. No lock: callers run this inside their own transactions.
  def self.insert_at_free_second(user, key, data)
    at = Time.current.change(usec: 0)

    INSERT_ATTEMPTS.times do
      row = { user_id: user.id, key: key, data: data, occurred_at: at }
      return if insert(row, unique_by: %i[user_id key occurred_at]).length.positive?

      at += 1.second
    end

    Sentry.capture_message("no free second for Loops event", extra: { user_id: user.id, key: key })
  end
  private_class_method :insert_at_free_second

  def self.coins_removed_reason(project, note: nil)
    key = if note.blank? then :approval_reversed
    elsif project.permanently_rejected? then :permanently_rejected
    else :approval_reversed_with_note
    end
    format(REASONS[key], title: project.title, note: note)
  end
end
