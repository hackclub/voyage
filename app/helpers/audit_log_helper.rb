# frozen_string_literal: true

module AuditLogHelper
  GROUPS = { "user" => "People", "order" => "Orders", "project" => "Projects", "hour_review" => "Hour reviews",
             "unified_review" => "Unified reviews", "shop_item" => "Shop items", "campaign" => "Campaigns",
             "doc" => "Docs", "announcement" => "Announcements", "message_boat" => "Message boats" }.freeze

  TARGET_TYPES = %w[User Project ShopOrder ShopItem Campaign Doc Announcement HourReview].freeze

  LABELS = {
    "message_boat.removed" => "Removed a message boat",
    "user.suspended" => "Suspended a user", "user.unsuspended" => "Lifted a suspension",
    "user.updated" => "Edited a user", "user.coins_adjusted" => "Adjusted coins",
    "user.impersonated" => "Viewed the site as a user", "user.impersonation_expired" => "Stopped viewing as a user",
    "user.drops_disabled" => "Disabled Slack drops", "user.drops_enabled" => "Enabled Slack drops",
    "user.hackatime_ban_overridden" => "Overrode a Hackatime ban",
    "user.hackatime_ban_override_cleared" => "Removed a Hackatime ban override",
    "user.sticker_granted" => "Granted a sticker", "user.sticker_revoked" => "Revoked a sticker",
    "project.revert" => "Reverted an approval", "project.release" => "Released a held reward",
    "project.deleted" => "Deleted a project", "project.restored" => "Restored a project",
    "project.permanently_rejected" => "Permanently rejected a project",
    "project.reships_allowed" => "Allowed reships of a project",
    "project.reopened" => "Reopened a rejected project", "order.reopened" => "Reopened an order",
    "hour_review.correct" => "Corrected approved hours", "unified_review.submit" => "Sent a review to the unified DB",
    "order.approved" => "Approved an order", "order.fulfilled" => "Fulfilled an order",
    "order.held" => "Held an order", "order.released" => "Released an order",
    "order.rejected" => "Rejected an order", "order.refunded" => "Refunded an order",
    "order.card_grant_requeued" => "Sent a card grant again",
    "order.card_grant_confirmed" => "Marked a card grant as sent", "hcb.connected" => "Connected HCB",
    "order.note_changed" => "Changed an order note",
    "order.buyer_note_changed" => "Updated the note to the buyer",
    "orders.exported" => "Downloaded orders as CSV",
    "orders.mailing_exported" => "Downloaded a mailing CSV of orders",
    "user.note_changed" => "Changed a staff note",
    "user.messaged" => "Sent a message",
    "users.messaged" => "Messaged a group"
  }.freeze

  def audit_label(action) = LABELS.fetch(action.action) { action.action.tr("._", "  ").capitalize }

  def audit_target_link(action)
    target = action.target
    return "#{action.target_type} ##{action.target_id} (deleted)" if target.nil?

    case target
    when User then link_to(target.display_name, admin_user_path(target), class: "link")
    when Project then link_to(target.title, admin_project_path(target), class: "link")
    when ShopOrder then link_to("Order ##{target.id}", fulfilment_order_path(target), class: "link")
    when ShopItem then link_to(target.name, edit_admin_shop_item_path(target), class: "link")
    when Campaign then link_to(target.title, admin_campaign_path(target), class: "link")
    else "#{action.target_type} ##{action.target_id}"
    end
  end

  # Field diffs are stored as {"from" => .., "to" => ..}; everything else is a plain value.
  def audit_details(action)
    return [] if action.details.blank?

    action.details.map do |key, value|
      text = if value.is_a?(Hash) && value.key?("to")
        "#{value['from'].presence || '—'} → #{value['to'].presence || '—'}"
      else
        value.to_s
      end
      [ key.to_s.humanize, text ]
    end
  end
end
