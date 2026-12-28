# frozen_string_literal: true

# A shop order that HCB pays as a card grant. Orders without a saved amount are sent by hand.
module CardGrantOrder
  extend ActiveSupport::Concern

  included do
    has_one :card_grant_payout, dependent: :restrict_with_error
  end

  def card_grant? = card_grant_cents.present?

  def card_grant_total_cents = card_grant_cents * quantity

  def card_grant_risks = CardGrant.risks_for(user)

  def needs_admin_approval? = card_grant? && card_grant_risks.any?

  def card_grant_sendable? = card_grant? && approved? && (card_grant_payout.nil? || card_grant_payout.failed?)

  def fulfillable_by?(actor)
    return true unless card_grant?
    return false if card_grant_payout&.unconfirmed?

    actor.admin? || card_grant_payout&.sent? || false
  end

  # Tries a failed or missing payment again. An unclear one needs `unclear: true`, because HCB may have paid it.
  def send_card_grant!(actor:, unclear: false)
    with_lock do
      return false unless card_grant? && approved? && !user.restriction_reason
      return false unless unclear ? card_grant_payout&.unclear? : card_grant_sendable?

      card_grant_payout&.queue_again!
      queue_card_grant_payout!
      AdminAction.record(actor: actor, target: self, action: "order.card_grant_requeued")
    end
    true
  end

  def confirm_card_grant!(actor:)
    with_lock do
      return false unless card_grant_payout&.unclear?

      card_grant_sent!(actor: actor)
      AdminAction.record(actor: actor, target: self, action: "order.card_grant_confirmed")
    end
    true
  end

  # The money has left, so this ignores a ban or suspension that began meanwhile.
  def card_grant_sent!(actor: nil, error: nil)
    with_lock do
      card_grant_payout.update!(status: :sent, sent_at: Time.current, error: error)
      update!(status: :fulfilled, fulfilled_by: actor, fulfilled_at: Time.current)
    end
  end

  private

  def queue_card_grant_payout!
    return unless card_grant?

    payout = card_grant_payout || create_card_grant_payout!(amount_cents: card_grant_total_cents)
    CardGrantPayoutJob.perform_later(payout.id) if payout.pending?
  end

  # False while HCB may be paying the order, so its status has to wait.
  def withdraw_card_grant_payout!
    return true if card_grant_payout.nil? || card_grant_payout.sent?
    return false if card_grant_payout.unconfirmed?

    card_grant_payout.destroy!
    self.card_grant_payout = nil
    true
  end

  # Returns a status only when the order moved.
  def review_card_grant!
    if (risks = card_grant_risks).any?
      hold!(actor: nil, reason: risks.join(" ")) && :on_hold
    elsif user.id_verified? && user.order_refusal.nil? && !region_mismatch?
      approve!(actor: nil) && :approved
    end
  end
end
