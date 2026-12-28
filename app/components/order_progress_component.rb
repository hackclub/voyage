# frozen_string_literal: true

# The buyer's view of where an order is: placed, then fulfilled, rejected or refunded, with the date of each.
class OrderProgressComponent < Ui::BaseComponent
  STEPS = {
    placed: { glyph: "✓", glyph_class: "chip--gold", label: "Placed", label_class: "font-bold" },
    fulfilled: { glyph: "⚑", glyph_class: "chip--green", label: "Fulfilled", label_class: "font-bold" },
    refunded: { glyph: "↩", glyph_class: "chip--red", label: "Refunded", label_class: "font-bold" },
    rejected: { glyph: "✕", glyph_class: "chip--red", label: "Rejected", label_class: "font-bold" },
    cancelled: { glyph: "↩", glyph_class: "", label: "Cancelled by you", label_class: "font-bold" },
    pending: { glyph: "…", glyph_class: "order-progress__glyph--pending", label: "Awaiting fulfilment",
               label_class: "font-semibold text-ink-500" }
  }.freeze

  WAITING_LABELS = { "approved" => "Approved, awaiting fulfilment",
                     "awaiting_verification" => "Awaiting ID verification",
                     "on_hold" => "On hold for review" }.freeze

  EXPLANATIONS = {
    "fulfilled" => "It's been sent or delivered digitally. You can track mailed items at mail.hackclub.com.",
    "refunded" => "Anything you spent on this order was returned.",
    "rejected" => "Staff rejected this order.",
    "cancelled" => "You cancelled this order. Anything you spent on it was returned.",
    "placed" => "Staff are getting it ready to send. Orders are sent by hand, so there's no exact date.",
    "approved" => "Your order was approved. It's waiting to be sent.",
    "awaiting_verification" => "Orders are only sent to people with a verified ID.",
    "on_hold" => "Staff are checking your order before it's sent."
  }.freeze

  def initialize(order:)
    @order = order
  end

  private

  attr_reader :order

  def steps
    @steps ||= [
      STEPS[:placed].merge(at: order.created_at, last: false, key: :placed, explanation: "We've got your order."),
      closing_step.merge(last: true, key: :latest, explanation: explanation)
    ]
  end

  def explanation
    return "We sent this through HCB." if order.fulfilled? && order.card_grant? && order.card_grant_payout&.sent?

    text = EXPLANATIONS.fetch(order.status)
    return text unless order.rejected? && order.external_note.present?

    "#{text} The shop's note says why."
  end

  def closing_step
    return STEPS[:fulfilled].merge(at: order.fulfilled_at, note: order.external_note.presence) if order.fulfilled?
    return STEPS[:refunded].merge(at: order.refunded_at, note: order.external_note.presence) if order.refunded?
    return STEPS[:rejected].merge(at: order.rejected_at, note: order.external_note.presence) if order.rejected?
    return STEPS[:cancelled].merge(at: order.cancelled_at) if order.cancelled?

    STEPS[:pending].merge(label: WAITING_LABELS.fetch(order.status, STEPS[:pending][:label]),
                          waiting_on: (order.status.to_sym if order.awaiting_verification? || order.on_hold?))
  end

  def verification_url = Rails.application.config.hack_club_auth.base_url
end
