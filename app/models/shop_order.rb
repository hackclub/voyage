# frozen_string_literal: true

class ShopOrder < ApplicationRecord
  include CardGrantOrder

  enum :status, { placed: 0, fulfilled: 1, refunded: 2, awaiting_verification: 3, on_hold: 4,
                  rejected: 5, approved: 6, cancelled: 7 }, validate: true, default: :placed

  # Orders in these statuses gave their coins, gems and stock back.
  RETURNED_STATUSES = %w[refunded rejected cancelled].freeze
  # Approved orders may already be packed, and held ones are under review.
  CANCELLABLE_STATUSES = %w[placed awaiting_verification].freeze
  OPEN_STATUSES = %w[placed approved awaiting_verification on_hold].freeze
  STATUS_LABELS = { "placed" => "Waiting", "approved" => "Approved", "awaiting_verification" => "Awaiting ID",
                    "on_hold" => "On hold", "fulfilled" => "Fulfilled", "rejected" => "Rejected",
                    "refunded" => "Refunded", "cancelled" => "Cancelled" }.freeze

  enum :region, ShopItemRegion.regions, validate: true

  belongs_to :user
  belongs_to :shop_item
  belongs_to :fulfilled_by, class_name: "User", optional: true
  belongs_to :refunded_by, class_name: "User", optional: true
  belongs_to :approved_by, class_name: "User", optional: true
  belongs_to :held_by, class_name: "User", optional: true
  belongs_to :rejected_by, class_name: "User", optional: true

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :counted, -> { where.not(status: RETURNED_STATUSES).or(where(coins_kept: true)) }
  scope :unfinished, -> { where(status: OPEN_STATUSES) }
  scope :shipping_to, lambda { |country|
    where("lower(btrim(substring(shipping_address from '[^\\n]*$'))) = ?", country.to_s.squish.downcase)
  }

  FAILED_INTEGRITY = "A project of the buyer's failed its integrity check."
  CROSS_REGION = "Bought outside the region of the buyer's address on file, with a typed shipping address."
  NO_ADDRESS = "The buyer has no address on Hack Club Auth yet."
  ADDRESS_OUTSIDE_REGION = "The buyer's address on file is outside the region the order was placed in."
  NO_HACKATIME = "The buyer hasn't linked Hackatime yet."

  validates :quantity, numericality: { greater_than_or_equal_to: 1, only_integer: true }
  validates :unit_coins, :total_coins, :unit_gems, :total_gems,
            numericality: { greater_than_or_equal_to: 0, only_integer: true }
  validates :user_note, :shipping_address, length: { maximum: 500 }, allow_blank: true
  validates :admin_note, length: { maximum: 2_000 }, allow_blank: true
  validates :shipping_name, presence: true, length: { maximum: 200 }, on: :shipping
  validates :shipping_address, presence: true, on: :shipping
  validates :external_note, length: { maximum: 500 }, allow_blank: true

  # Bypasses `place` deliberately: an earned reward is never blocked by price, stock or listing status.
  # It still waits for a verified ID before it can ship.
  def self.place_reward!(user:, item:, user_note:, admin_note:)
    hold = user.restriction_reason || country_hold_reason(user)
    create!(user: user, shop_item: item, item_name: item.name, quantity: 1,
            status: hold ? :on_hold : user.initial_order_status, hold_reason: hold, held_at: (Time.current if hold),
            region: user.home_region,
            shipping_name: user.shipping_name, shipping_address: user.address_lines.join("\n"),
            unit_coins: 0, total_coins: 0, unit_gems: 0, total_gems: 0,
            user_note: user_note.to_s[0, 500].presence, admin_note: admin_note)
  end

  # Balance check + write, and stock check + decrement, are each one transaction so two tabs can't both spend the same coins or stock.
  def self.place(user:, item:, region:, quantity:, option_value_ids: [], user_note: nil,
                 shipping_address: nil, shipping_address_id: nil, expected_unit_coins: nil, expected_unit_gems: nil)
    region_row = item.region_row(region)
    order = new(user: user, shop_item: item, item_name: item.name, region: region,
                quantity: quantity.to_i, status: :placed, user_note: user_note.to_s.gsub("\r\n", "\n").presence,
                shipping_name: user.shipping_name)

    if (refusal = user.order_refusal(tutorial: item.tutorial_reward?))
      order.errors.add(:base, refusal)
      return order
    end
    order.status = user.initial_order_status
    if (hold = country_hold_reason(user))
      order.assign_attributes(status: :on_hold, hold_reason: hold, held_at: Time.current)
    elsif order.region_mismatch?
      order.assign_attributes(status: :on_hold, hold_reason: CROSS_REGION, held_at: Time.current)
    end
    if shipping_address_id.present?
      if item.tutorial_reward?
        order.errors.add(:base, "Tutorial stickers use the address on your Hack Club Auth account.")
        return order
      end

      address = HackClubAuth::ShippingAddresses.for_region(user, region).find { |a| a["id"] == shipping_address_id }
      unless address
        order.errors.add(:base, "That shipping address is unavailable. Refresh checkout and try again.")
        return order
      end

      order.shipping_name = HackClubAuth::ShippingAddresses.name(address, user)
      order.shipping_address = HackClubAuth::ShippingAddresses.lines(address).join("\n")
      if order.shipping_name.length > 200 || order.shipping_address.length > 500
        order.errors.add(:base, "That shipping address is too long. Update it on Hack Club Auth and try again.")
        return order
      end
    else
      # Outside the home region the buyer types the address at checkout.
      order.shipping_address = if order.region_mismatch?
        shipping_address.to_s.gsub("\r\n", "\n").strip.presence
      else
        user.address_lines.join("\n").presence
      end
    end

    if region_row.nil? || !region_row.available?
      order.errors.add(:base, "That item doesn't ship to your region.")
      return order
    end
    unless item.active?
      order.errors.add(:base, "#{item.name} isn't available right now.")
      return order
    end
    if order.quantity < 1
      order.errors.add(:base, "Quantity must be at least 1.")
      return order
    end
    # The browsing region is the buyer's pick, so an order outside their address's region needs an address in that region.
    if order.region_mismatch? && order.shipping_address.blank?
      home = ShopItemRegion::LABELS.fetch(order.home_region)
      label = ShopItemRegion::LABELS.fetch(region)
      order.errors.add(:base, "Your address on file is in #{home}, but this order is from the #{label} shop. " \
                              "Add a shipping address in #{label}, or switch back to the #{home} shop.")
      return order
    end
    if !order.region_mismatch? && !user.address_on_file? && shipping_address_id.blank?
      unless item.tutorial_reward?
        order.errors.add(:base, "You have no shipping address. Add one to place this order.")
        return order
      end
      order.assign_attributes(status: :on_hold, hold_reason: NO_ADDRESS, held_at: Time.current)
    end
    if item.tutorial_reward? && !user.hackatime_connected? && (!order.on_hold? || order.hold_reason == NO_ADDRESS)
      order.assign_attributes(status: :on_hold, hold_reason: NO_HACKATIME, held_at: Time.current)
    end

    unit_coins = item.price_in(region)
    total_coins = unit_coins * order.quantity
    # A zero price means a mispriced region/sale, not a freebie.
    if unit_coins.to_i < 1
      order.errors.add(:base, "That item isn't priced for your region right now.")
      return order
    end
    if item.tutorial_reward? && order.quantity != 1
      order.errors.add(:base, "There's one pack of tutorial stickers per person.")
      return order
    end
    if (problem = option_problem(item, option_value_ids))
      order.errors.add(:base, problem)
      return order
    end
    order.unit_coins = unit_coins
    order.total_coins = total_coins
    order.unit_gems = item.gem_cost
    order.total_gems = item.gem_cost * order.quantity

    # Refuse if the price moved since the page loaded, instead of silently charging the new price.
    if (expected_unit_coins.present? && expected_unit_coins.to_i != unit_coins) ||
       (expected_unit_gems.present? && expected_unit_gems.to_i != order.unit_gems)
      order.errors.add(:base, "The price for this item changed while you were checking out! " \
                              "It's now #{order.each_line} each.")
      return order
    end

    transaction do
      user.lock!
      item.lock!
      if item.tutorial_reward? && !user.tutorial_reward_available?
        order.errors.add(:base, user.tutorial_finished? ? "You've already bought or skipped the tutorial stickers." :
                                                         "You need to finish the tutorial before you can buy the tutorial stickers.")
        next
      end
      unless item.in_stock?(order.quantity)
        order.errors.add(:base, "Only #{item.stock} left in stock.")
        next
      end
      if user.spendable_coins < total_coins
        order.errors.add(:base, "That would cost #{total_coins} coins. You only have " \
                                "#{user.spendable_coins} coins.")
        next
      end
      if order.total_gems.positive? && user.spendable_gems < order.total_gems
        gems = order.total_gems
        order.errors.add(:base, "That would cost #{gems} #{'gem'.pluralize(gems)}. You only have " \
                                "#{user.spendable_gems} #{'gem'.pluralize(user.spendable_gems)}.")
        next
      end

      # take_from_stock! is the concurrency-safe stock check; a lost race rolls back so nothing is held against an order that never happened.
      item.take_from_stock!(order.quantity) or
        begin
          order.errors.add(:base, "This item just went out of stock!")
          raise ActiveRecord::Rollback
        end
      order.option_values = option_labels(item, option_value_ids)
      order.stock_taken = item.unlimited_stock? ? 0 : order.quantity
      order.card_grant_cents = item.card_grant_cents if Hcb.enabled?
      order.save!
    end

    order
  end

  # Pricing falls back to the USA region for a country no region lists, so a person checks where it ships.
  def self.country_hold_reason(user)
    return if ShopItemRegion.covers_country?(user.country)

    if user.country.blank?
      "The buyer has no country on file."
    else
      "The buyer's country (#{user.country.squish}) isn't in any shop region."
    end
  end

  def self.chosen_values(item, ids)
    ShopOptionValue.where(id: Array(ids)).joins(:shop_item_option).includes(:shop_item_option)
                   .where(shop_item_option: { shop_item_id: item.id }, available: true)
  end

  def self.option_labels(item, ids)
    chosen_values(item, ids).sort_by { |v| v.shop_item_option.position }.map(&:label)
  end

  # Every option that has something to pick needs exactly one pick.
  def self.option_problem(item, ids)
    picks = chosen_values(item, ids).group_by(&:shop_item_option_id)
    item.shop_item_options.includes(:shop_option_values).each do |option|
      next unless option.shop_option_values.any?(&:available?)

      count = picks.fetch(option.id, []).size
      return "Choose a #{option.name.downcase}." if count.zero?
      return "Choose only one #{option.name.downcase}." if count > 1
    end
    nil
  end
  private_class_method :chosen_values, :option_labels, :option_problem

  def home_region = user.home_region

  # Addresses are free text with the country on the last line; nil when that line is not a shop country.
  def shipping_country
    line = shipping_address.to_s.split("\n").map(&:strip).compact_blank.last
    line if line && ShopItemRegion.covers_country?(line)
  end

  # Read live off the address, not stored, so the fulfilment page keeps flagging the order if the address changes later.
  def region_mismatch? = region != home_region

  def price_line
    line = "#{total_coins} #{'coin'.pluralize(total_coins)}"
    return line if total_gems.zero?

    "#{line} and #{total_gems} #{'gem'.pluralize(total_gems)}"
  end

  def each_line
    line = "#{unit_coins} #{'coin'.pluralize(unit_coins)}"
    return line if unit_gems.zero?

    "#{line} and #{unit_gems} #{'gem'.pluralize(unit_gems)}"
  end

  # `note:` is buyer-facing (shown in their fulfilled notice), separate from `admin_note`.
  def fulfil!(actor:, note: nil)
    with_lock do
      return false unless placed? || approved?
      return false if user.restriction_reason
      return false unless fulfillable_by?(actor) && withdraw_card_grant_payout!

      update!(status: :fulfilled, fulfilled_by: actor, fulfilled_at: Time.current,
             external_note: note.presence)
      AdminAction.record(actor: actor, target: self, action: "order.fulfilled")
    end
    true
  end

  def fulfillable? = placed? || approved?

  # A nil actor is the automatic review.
  def approve!(actor:)
    held_for_hackatime = false
    with_lock do
      return false unless placed? || on_hold?
      return false if user.restriction_reason || !user.id_verified?
      return false if needs_admin_approval? && !actor&.admin?
      return false if on_hold? && !take_address_on_file

      held_for_hackatime = on_hold? && hold_reason == NO_HACKATIME
      self.released_at ||= Time.current if on_hold? && placement_hold?
      update!(status: :approved, hold_reason: nil, approved_by: actor, approved_at: Time.current)
      AdminAction.record(actor: actor, target: self, action: "order.approved")
      queue_card_grant_payout!
    end
    user.sync_hackatime_notice! if held_for_hackatime
    Notices.order_approved(self) if actor
    true
  end

  # `reason:` is set only by automatic holds; a fulfiller's hold is explained in the internal note.
  def hold!(actor:, reason: nil, announce: true)
    with_lock do
      return false unless placed? || approved? || awaiting_verification?
      return false unless withdraw_card_grant_payout!

      update!(status: :on_hold, held_by: actor, held_at: Time.current, hold_reason: reason)
      AdminAction.record(actor: actor, target: self, action: "order.held", changes: { "reason" => reason }.compact)
    end
    Notices.order_held(self) if announce
    true
  end

  def release!(actor:, announce: true)
    unannounced = false
    needs_admin = false
    with_lock do
      return false unless on_hold?
      unless take_address_on_file
        # A Hackatime hold keeps its reason, so an address arriving later doesn't release it.
        update!(hold_reason: NO_ADDRESS, held_by: nil) unless hold_reason.in?([ NO_ADDRESS, NO_HACKATIME ])
        return false
      end
      if card_grant? && (risks = card_grant_risks).any?
        needs_admin = true
        update!(hold_reason: risks.join(" "), held_by: nil)
        next
      end

      unannounced = hold_reason == NO_HACKATIME
      self.released_at ||= Time.current if placement_hold?
      update!(status: released_status, hold_reason: nil)
      AdminAction.record(actor: actor, target: self, action: "order.released")
    end
    if needs_admin
      Notices.card_grant_needs_approval(self) if saved_change_to_hold_reason? && !actor&.admin?
      return false
    end
    ShopAutoApproveJob.perform_later(id) if card_grant? && placed?
    # A Hackatime hold skipped the order-placed message, so releasing it sends that instead.
    if unannounced
      user.sync_hackatime_notice!
      Notices.order_placed(self)
      ShopAutoApproveJob.perform_later(id) if placed?
    elsif announce
      Notices.order_released(self)
    end
    true
  end

  def hackatime_linked!
    with_lock do
      return false unless on_hold? && hold_reason == NO_HACKATIME && held_by_id.nil?

      if user.address_on_file?
        self.shipping_name = user.shipping_name
        self.shipping_address = user.address_lines.join("\n")
      end
      hold = user.restriction_reason || self.class.country_hold_reason(user)
      hold ||= NO_ADDRESS unless user.address_on_file?
      hold ||= ADDRESS_OUTSIDE_REGION if region_mismatch?
      if hold
        update!(hold_reason: hold)
      else
        update!(status: user.initial_order_status, hold_reason: nil, released_at: Time.current)
        AdminAction.record(actor: nil, target: self, action: "order.released")
      end
    end
    Notices.order_placed(self) unless user.restriction_reason
    ShopTransactionJob.perform_later(id)
    ShopAutoApproveJob.perform_later(id) if placed?
    true
  end

  # `note:` is the reason the buyer sees. `keep_coins:` leaves the order's coins spent.
  def reject!(actor:, note: nil, keep_coins: false)
    held_for_hackatime = false
    with_lock do
      return false unless status.in?(OPEN_STATUSES) && withdraw_card_grant_payout!

      held_for_hackatime = on_hold? && hold_reason == NO_HACKATIME
      update!(status: :rejected, rejected_by: actor, rejected_at: Time.current, external_note: note.presence,
              coins_kept: keep_coins)
      return_stock!
      AdminAction.record(actor: actor, target: self, action: "order.rejected",
                         changes: (keep_coins ? { "coins_kept" => true } : {}))
    end
    user.sync_hackatime_notice! if held_for_hackatime
    true
  end

  def address_arrived!
    with_lock do
      return false unless on_hold? && hold_reason == NO_ADDRESS

      self.shipping_name = user.shipping_name
      self.shipping_address = user.address_lines.join("\n")
      hold = user.restriction_reason || self.class.country_hold_reason(user)
      hold ||= ADDRESS_OUTSIDE_REGION if region_mismatch?
      if hold
        update!(hold_reason: hold)
      else
        update!(status: user.initial_order_status, hold_reason: nil, released_at: Time.current)
        AdminAction.record(actor: nil, target: self, action: "order.released")
      end
    end
    Notices.order_region_changed(self) if region_mismatch?
    ShopTransactionJob.perform_later(id)
    ShopAutoApproveJob.perform_later(id) if placed?
    true
  end

  def verification_cleared!
    with_lock do
      return false unless awaiting_verification?

      update!(status: :placed)
    end
    Notices.order_verified(self)
    true
  end

  # Holds any order from a buyer with a failed integrity check; approves only items marked for it,
  # bought by a verified buyer whose work has already passed one.
  # Locked so a fulfiller's decision made after the order was queued for review always stands.
  def auto_review!
    outcome = with_lock do
      return unless placed?

      if card_grant?
        review_card_grant!
      elsif user.projects.integrity_failed.exists?
        hold!(actor: nil, reason: FAILED_INTEGRITY) && :on_hold
      elsif auto_approvable?
        approve!(actor: nil) && :approved
      end
    end
    Notices.card_grant_needs_approval(self) if card_grant? && outcome == :on_hold
    outcome
  end

  def auto_approvable?
    shop_item.auto_approve? && user.id_verified? && user.order_refusal.nil? &&
      !region_mismatch? && user.projects.integrity_passed.exists?
  end

  def buyer_note!(note, actor:)
    with_lock do
      return false unless fulfilled? && update(external_note: note.to_s.strip.presence)
      return true unless saved_change_to_external_note?

      AdminAction.record(actor: actor, target: self, action: "order.buyer_note_changed")
    end
    true
  end

  def shipping_editable? = status.in?(OPEN_STATUSES)

  def change_shipping!(name:, address:, actor:)
    with_lock do
      next false unless shipping_editable?

      self.shipping_name = name.to_s.strip
      self.shipping_address = address.to_s.gsub("\r\n", "\n").strip.presence
      next false unless save(context: :shipping)

      changes = AdminAction.diff(self, %w[shipping_name shipping_address])
      AdminAction.record(actor: actor, target: self, action: "order.shipping_changed", changes: changes) if changes.any?
      true
    end
  end

  def note!(note, actor:)
    return false unless update(admin_note: note)

    AdminAction.record(actor: actor, target: self, action: "order.note_changed") if saved_change_to_admin_note?
    true
  end

  # Idempotent by status (double-click refunds once); locked to prevent double-crediting stock.
  # The tutorial stickers are part of onboarding, so they can't be cancelled to get the coins back.
  # A payout left on a waiting order means that HCB already paid it.
  def cancellable?
    status.in?(CANCELLABLE_STATUSES) && !shop_item&.tutorial_reward? && !(card_grant? && card_grant_payout)
  end

  def cancel!
    with_lock do
      return false unless cancellable?

      update!(status: :cancelled, cancelled_at: Time.current)
      return_stock!
      release_reward_claims!
    end
    true
  end

  def reward? = total_coins.zero? && total_gems.zero? && !shop_item&.tutorial_reward?

  def refundable? = status.in?(OPEN_STATUSES) || fulfilled?

  # `note:` is the reason the buyer sees. `internal_reason:` is staff-only.
  # A fulfilled order's item has left the warehouse, so its stock stays taken.
  def refund!(actor:, note: nil, internal_reason: nil)
    held_for_hackatime = false
    with_lock do
      return false unless refundable? && withdraw_card_grant_payout!

      held_for_hackatime = on_hold? && hold_reason == NO_HACKATIME
      shipped = fulfilled?
      update!(status: :refunded, refunded_by: actor, refunded_at: Time.current, external_note: note.presence)
      return_stock! unless shipped
      AdminAction.record(actor: actor, target: self, action: "order.refunded",
                         changes: { "internal_reason" => internal_reason.presence,
                                    "reason" => (note.presence if shipped), "was_fulfilled" => (true if shipped) }.compact)
    end
    user.sync_hackatime_notice! if held_for_hackatime
    true
  end

  # Undoes a "fulfilled" marked by mistake; the order goes back to the queue as approved, or on hold for a restricted buyer.
  def reopen!(actor:, reason:)
    raise ArgumentError, "a reopen needs a reason" if reason.blank?

    with_lock do
      return false unless fulfilled?

      assign_attributes(status: :approved, fulfilled_by: nil, fulfilled_at: nil, external_note: nil,
                        approved_by: actor, approved_at: Time.current)
      if (hold = user.restriction_reason)
        assign_attributes(status: :on_hold, hold_reason: hold, held_by: nil, held_at: Time.current)
      end
      save!
      AdminAction.record(actor: actor, target: self, action: "order.reopened", changes: { "reason" => reason })
    end
    true
  end

  def refund_internal_reason
    AdminAction.where(target: self, action: "order.refunded").order(:id).last&.details&.dig("internal_reason")
  end

  private

  # Tutorial stickers are the only order placed without an address, and a Hackatime or ban hold can replace that hold.
  # Only a hold from placement delayed the stickers email; moving released_at on a later hold would resend it.
  # A ban hold that replaced the Hackatime hold keeps the placement's held_at, so it counts as from placement too.
  def placement_hold?
    hold_reason.in?([ NO_HACKATIME, NO_ADDRESS ]) || (held_at.present? && held_at <= created_at + 1.minute)
  end

  def take_address_on_file
    return true unless shop_item.tutorial_reward? && !region_mismatch?
    return true if AdminAction.exists?(target: self, action: "order.shipping_changed")
    return false unless user.address_on_file?

    self.shipping_name = user.shipping_name
    self.shipping_address = user.address_lines.join("\n")
    true
  end

  def released_status
    return :awaiting_verification unless user.id_verified?
    return :approved if approved_at && !user.restriction_reason && !card_grant?

    :placed
  end

  def release_reward_claims!
    CampaignEnrollment.where(reward_order_id: id).update_all(reward_order_id: nil)
    CampaignStepCompletion.where(reward_order_id: id).update_all(reward_order_id: nil)
  end

  def return_stock!
    return unless stock_taken.positive?

    shop_item.return_to_stock!(stock_taken)
    update_column(:stock_taken, 0)
  end
end
