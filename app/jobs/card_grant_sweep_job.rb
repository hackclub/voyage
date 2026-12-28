# frozen_string_literal: true

# Picks up payouts that waited on HCB, on Hackatime or on another payout to the same grant.
class CardGrantSweepJob < ApplicationJob
  queue_as :default

  def perform
    late = CardGrantPayout.late.order(:id).first if Hcb.enabled?
    Notices.card_grants_waiting(late) if late

    payouts = CardGrantPayout.stale
    payouts = payouts.or(CardGrantPayout.pending) if Hcb.enabled?
    payouts.order(:id).ids.each { |id| CardGrantPayoutJob.perform_later(id) }
  end
end
