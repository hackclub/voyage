# frozen_string_literal: true

module Hcb
  # Sends one payout: claims it, then creates the member's grant for the item or tops up the open one.
  # HCB has no idempotency key, so a request without a clear answer is checked against HCB's records and never just resent.
  class Payment
    CLOCK_SKEW = 1.minute
    # 401: refreshing HCB's token in one job revokes the token that another job is using.
    RETRIED_STATUSES = [ 401, 429 ].freeze

    def initialize(payout)
      @payout = payout
      @order = payout.shop_order
    end

    def run
      return check_unanswered if payout.stale?
      return unless payout.pending? && Hcb.enabled?
      return unless hackatime_checked? && claim

      send_money
    end

    private

    attr_reader :payout, :order, :grant, :client

    def item = order.shop_item

    # A new ban puts the buyer's open orders on hold, which removes this payout.
    def hackatime_checked?
      user = order.user
      return true unless user.hackatime_connected?

      level = Hackatime::Client.new(user.hackatime_access_token).trust_level
      return wait("Hackatime didn't answer, so the ban check is still waiting.") if level.blank?

      user.record_hackatime_trust!(level)
      true
    rescue Hackatime::Client::Unauthorized
      @hackatime_refused = true
    rescue Hackatime::Client::Error
      wait("Hackatime didn't answer, so the ban check is still waiting.")
    end

    def wait(message)
      # Another job may have sent the payout during the request.
      CardGrantPayout.where(id: payout.id, status: payout.status).update_all(error: message, updated_at: Time.current)
      false
    end

    def claim
      risky = false
      claimed = order.with_lock do
        @payout = order.card_grant_payout
        next false unless payout&.pending? && order.approved?

        if (restriction = order.user.restriction_reason)
          order.hold!(actor: nil, reason: restriction)
          next false
        end

        risks = order.card_grant_risks
        risks |= [ CardGrant::NO_HACKATIME ] if @hackatime_refused
        if risks.any? && !order.approved_by&.admin?
          order.hold!(actor: nil, reason: risks.join(" "))
          risky = true
          next false
        end

        @grant = CardGrant.open.create_with(email: order.user.email)
                          .find_or_create_by!(user: order.user, shop_item: order.shop_item)
        grant.lock!
        next false if grant.closed_at || grant.payouts.unconfirmed.exists?

        payout.update!(status: :sending, card_grant: grant, claim_token: SecureRandom.uuid, claimed_at: Time.current,
                       error: nil)
        true
      end
      if risky
        Notices.card_grant_needs_approval(order)
        ShopTransactionJob.perform_later(order.id)
      end
      claimed
    end

    def send_money
      unless item.card_grant_restricted?
        return fail!("The item has no merchant IDs or pre-authorization. Add one, then send again.")
      end

      @client = Client.new
      remote = open_remote_grant
      remote ? top_up(remote) : create
    rescue Refused => e
      e.status.in?(RETRIED_STATUSES) ? unclaim(e.message) : fail!(e.message)
    rescue NotConnected, Unavailable => e
      # Once HCB was asked, the payout stays "sending" until check_unanswered reads what HCB did.
      unclaim(e.message) unless @requested
    end

    # Nil when a new grant is needed: there's none yet, HCB cancelled or expired it, or it lacks pre-authorization,
    # which HCB only sets when a grant is created.
    def open_remote_grant
      return unless grant.hcb_id

      remote = client.card_grant(grant.hcb_id)
      return remote if remote["status"] == "active" && pre_authorization_matches?(remote)

      while_claimed do
        grant.update!(closed_at: Time.current)
        @grant = CardGrant.create!(user: order.user, shop_item: item, email: order.user.email)
        payout.update!(card_grant: grant)
      end
      nil
    end

    def create
      return unless while_claimed { grant.update!(email: order.user.email) } && request_starts

      remote = client.create_card_grant(amount_cents: payout.amount_cents, email: grant.email,
                                        purpose: CardGrant.purpose_for(item),
                                        instructions: CardGrant.instructions_for(item),
                                        invite_message: CardGrant.invite_message_for(item),
                                        merchant_ids: item.merchant_ids,
                                        pre_authorization_required: item.pre_authorization_required?)
      adopt(remote)
    end

    def adopt(remote)
      warnings = [
        ("HCB didn't save the merchant IDs on this grant. Check it on HCB now." unless merchants_match?(remote)),
        ("HCB didn't turn on pre-authorization for this grant. Check it on HCB now." unless pre_authorization_matches?(remote))
      ].compact
      sent!(topped_up: false, hcb_id: remote.fetch("id"), warning: warnings.join(" ").presence)
    end

    def top_up(remote)
      remote = client.update_card_grant(grant.hcb_id, purpose: CardGrant.purpose_for(item),
                                                      instructions: CardGrant.instructions_for(item),
                                                      merchant_ids: item.merchant_ids)
      return fail!("HCB didn't save the merchant IDs on this grant.") unless merchants_match?(remote)
      return unless request_starts(amount_before_cents: Integer(remote.fetch("amount_cents")))

      client.top_up(grant.hcb_id, amount_cents: payout.amount_cents)
      sent!(topped_up: true)
    end

    def merchants_match?(remote)
      Array(remote["merchant_lock"]).flat_map { it.to_s.split(",") }.map(&:strip).sort == item.merchant_ids.sort
    end

    def pre_authorization_matches?(remote)
      !item.pre_authorization_required? || remote["pre_authorization_required"] == true
    end

    # False when another job took the payout over while this one was stalled.
    def request_starts(amount_before_cents: nil)
      now = Time.current
      @requested = CardGrantPayout.sending.where(id: payout.id, claim_token: payout.claim_token)
                                  .update_all(requested_at: now, amount_before_cents: amount_before_cents,
                                              updated_at: now) == 1
    end

    def check_unanswered
      @grant = payout.card_grant
      return unclaim(nil) unless payout.requested_at

      @client = Client.new
      payout.amount_before_cents ? check_top_up : check_create
    rescue Refused => e
      e.status == 404 ? unclear!(e.message) : wait(e.message)
    rescue NotConnected, Unavailable => e
      wait(e.message)
    end

    def check_top_up
      now = Integer(client.card_grant(grant.hcb_id).fetch("amount_cents"))
      case now
      when payout.amount_before_cents then not_paid
      when payout.amount_before_cents + payout.amount_cents then sent!(topped_up: true)
      else unclear!("The grant's total on HCB is #{CardGrant.dollars(now)}, which doesn't match this payment.")
      end
    end

    def check_create
      matches = client.card_grants.select { created_by_this_payout?(it) }
      case matches.size
      when 0 then not_paid
      when 1 then adopt(matches.first)
      else unclear!("HCB has #{matches.size} grants that match this payment.")
      end
    end

    def not_paid
      message = "HCB didn't process the payment."
      payout.created_at < CardGrantPayout::LATE_AFTER.ago ? fail!(message) : unclaim(message)
    end

    def created_by_this_payout?(remote)
      remote["email"].to_s.casecmp?(grant.email.strip) &&
        remote["purpose"].to_s.end_with?(CardGrant.purpose_suffix(item)) &&
        remote["amount_cents"] == payout.amount_cents &&
        Time.zone.parse(remote["created_at"].to_s).to_i >= (payout.requested_at - CLOCK_SKEW).to_i &&
        !CardGrant.exists?(hcb_id: remote["id"])
    end

    # Runs the block only if this job still holds the payout.
    def while_claimed
      order.with_lock do
        current = order.card_grant_payout
        next false unless current&.sending? && current.claim_token == payout.claim_token

        @payout = current
        yield
        true
      end
    end

    def unclaim(message) = while_claimed { payout.queue_again!(error: message) }

    def fail!(message)
      Notices.card_grant_not_sent(order, message) if while_claimed { payout.update!(status: :failed, error: message) }
    end

    def unclear!(message)
      Notices.card_grant_unclear(order, message) if while_claimed { payout.update!(status: :unclear, error: message) }
    end

    def sent!(topped_up:, hcb_id: nil, warning: nil)
      saved = while_claimed do
        payout.card_grant.update!(hcb_id: hcb_id) if hcb_id
        order.card_grant_sent!(error: warning)
      end
      return unless saved

      ShopTransactionJob.perform_later(order.id)
      Notices.card_grant_not_locked(order, warning) if warning
      Notices.card_grant_sent(order, topped_up: topped_up)
    end
  end
end
