# frozen_string_literal: true

# An approval is 2 rows (participant-facing word + internal justification), so a reader never has to ask which half they are allowed to see.
class ProjectEvent < ApplicationRecord
  belongs_to :project
  belongs_to :actor, class_name: "User", optional: true

  enum :kind, {
    shipped: 0,      # shipped for the first time
    reshipped: 1,    # shipped again, after a rejection or an edit
    commented: 2,    # a reviewer or an admin said something
    rejected: 3,     # rejected, with the reason as the body
    approved: 4,     # accepted, with the word to the participant as the body
    justified: 5,    # the internal case for a decision
    edited: 6,       # fields changed, with the diff in `details`
    deleted: 7,      # taken down by an admin, with the reason as the body
    restored: 8,     # put back
    devlogged: 9,    # a devlog was validated, with its opening as the body
    flagged: 10,     # escalated to an admin, with the concern as the body
    unflagged: 11,   # put back in the standard queue by an admin
    hours: 12,       # the hours an approval covered, with the reasoning as the body
    reverted: 13,    # an admin took the approval back, with the reason as the body
    returned: 14,    # sent back to the reviewer to fix, with the reason as the body
    assigned: 15,    # tagged for a reviewer, with the reviewer in `details`
    unassigned: 16,  # the tag removed
    checks_overridden: 17 # a reviewer let hard check failures through, with the reason as the body
  }, validate: true

  # Named `shared`/`internal` (not `public`/`public?`) to avoid colliding with Object#public.
  enum :visibility, { shared: 0, internal: 1 }, validate: true

  scope :shared, -> { where(visibility: :shared) }

  def anchor = "event-#{id}"
  scope :oldest_first, -> { order(:created_at, :id) }

  validates :body, presence: true, if: :body_required?
  validates :body, length: { maximum: 5_000 }, allow_blank: true

  def readonly? = persisted?

  def decision? = approved? || rejected?

  def review_reply? = commented? && shared? && details&.key?("review_event_id")

  def replyable_by?(user)
    return false unless decision? && shared? && user.present?

    user.id == project.user_id || (user.can_review? && (user.id == actor_id || user.admin?))
  end

  def note_editable_by?(user)
    decision? && shared? && user.present? && user.can_review? &&
      project.user_id != user.id && (actor_id == user.id || user.admin?)
  end

  # Events are otherwise immutable. Keep the previous text in the audit log and
  # leave the verdict, timestamp, hours and payout references untouched.
  def edit_note!(by:, body:)
    transaction do
      entry = self.class.lock.find(id)
      return false unless entry.note_editable_by?(by)

      replacement = entry.dup
      replacement.body = body.to_s.strip
      unless replacement.valid?
        errors.merge!(replacement.errors)
        self.body = replacement.body
        return false
      end
      return true if entry.body == replacement.body

      details = (entry.details || {}).merge("note_edited_at" => Time.current.iso8601)
      self.class.where(id: id).update_all(body: replacement.body, details: details)
      AdminAction.record(actor: by, target: entry, action: "review.note_edited",
                         changes: { "body" => { "from" => entry.body, "to" => replacement.body } })
      true
    end
  end

  def note_edited? = details&.key?("note_edited_at")

  private

  def body_required? = commented? || decision? || justified? || flagged? || hours? ||
                       reverted? || returned? || checks_overridden?
end
