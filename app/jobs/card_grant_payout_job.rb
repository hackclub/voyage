# frozen_string_literal: true

# Safe to run twice: Hcb::Payment claims the payout before it asks HCB for anything.
class CardGrantPayoutJob < ApplicationJob
  queue_as :default
  self.enqueue_after_transaction_commit = true

  # The payout is gone once its order is held, rejected or refunded.
  def perform(payout_id)
    payout = CardGrantPayout.find_by(id: payout_id)
    Hcb::Payment.new(payout).run if payout
  end
end
