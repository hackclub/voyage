# frozen_string_literal: true

# The one HCB payment for a card grant order. Status changes happen under the order's row lock.
class CardGrantPayout < ApplicationRecord
  belongs_to :shop_order
  belongs_to :card_grant, optional: true

  # sending: claimed by a job, and HCB may have been asked. unclear: HCB was asked and its records don't settle it.
  enum :status, { pending: 0, sending: 1, sent: 2, failed: 3, unclear: 4 }, validate: true

  STALE_AFTER = 5.minutes
  LATE_AFTER = 1.hour

  scope :unconfirmed, -> { where(status: %i[sending unclear]) }
  scope :stale, -> { sending.where("COALESCE(requested_at, claimed_at) < ?", STALE_AFTER.ago) }
  # A payout without an error is waiting for another payout to the same grant.
  scope :late, -> { where(status: %i[pending sending]).where.not(error: nil).where(created_at: ...LATE_AFTER.ago) }

  def unconfirmed? = sending? || unclear?

  def stale? = sending? && (requested_at || claimed_at) < STALE_AFTER.ago

  def queue_again!(error: nil)
    update!(status: :pending, error: error, claim_token: nil, claimed_at: nil, requested_at: nil,
            amount_before_cents: nil)
  end
end
