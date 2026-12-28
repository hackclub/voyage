# frozen_string_literal: true

module Fulfilment
  class OrdersController < ApplicationController
    before_action :require_fulfiller!
    before_action :set_order, except: %i[index export mailing_export bulk_approve bulk_fulfil]
    before_action :refuse_own_order, except: %i[index export mailing_export bulk_approve bulk_fulfil show]
    before_action :require_admin_once_shipped, only: %i[refund reopen]
    before_action :require_card_grant_admin, only: %i[send_card_grant confirm_card_grant]
    before_action :refuse_unconfirmed_payment, only: %i[fulfil hold reject refund]

    BULK_LIMIT = 100

    def index
      @orders = paginate(filtered_orders)
      @shop_items = ShopItem.order(:name)
      @filtered_user = User.find_by(id: params[:user_id]) if params[:user_id].present?
    end

    # Includes shipping addresses, so every download is logged.
    def export
      export = ShopOrderExport.new(filtered_orders)
      AdminAction.record(actor: current_user, target: current_user, action: "orders.exported",
                         changes: { "filters" => params.permit(*EXPORT_FILTERS).to_h.compact_blank })
      send_data export.to_csv, filename: export.filename, type: "text/csv"
    end

    def mailing_export
      export = ShopOrderMailingExport.new(filtered_orders)
      AdminAction.record(actor: current_user, target: current_user, action: "orders.mailing_exported",
                         changes: { "filters" => params.permit(*EXPORT_FILTERS).to_h.compact_blank })
      send_data export.to_csv, filename: export.filename, type: "text/csv"
    end

    def show
      @sources = @order.shop_item.shop_item_sources.select { |s| s.region == @order.region }
      @region_row = @order.shop_item.region_row(@order.region)
      @earlier_orders = @order.user.shop_orders.where(created_at: ...@order.created_at).count
      @address_editor = AdminAction.where(target: @order, action: "order.shipping_changed").newest_first.first&.actor
      unless @order.fulfillable?
        @next_order = ShopOrder.where(status: %w[placed approved]).where.not(id: @order.id)
                               .order(:created_at, :id).first
      end
    end

    # admin_note is internal; the buyer never sees it.
    def update
      if @order.note!(params.expect(shop_order: [ :admin_note ])[:admin_note], actor: current_user)
        redirect_to fulfilment_order_path(@order), notice: "Note saved."
      else
        redirect_to fulfilment_order_path(@order),
                    alert: @order.errors.full_messages.to_sentence
      end
    end

    def shipping
      attrs = params.expect(shop_order: %i[shipping_name shipping_address])
      if @order.change_shipping!(name: attrs[:shipping_name], address: attrs[:shipping_address], actor: current_user)
        redirect_to fulfilment_order_path(@order), notice: "Address saved."
      else
        alert = @order.errors.full_messages.to_sentence.presence || "Only an open order's address can be changed."
        redirect_to fulfilment_order_path(@order), alert: alert
      end
    end

    def fulfil
      note = params.expect(shop_order: [ :external_note ])[:external_note]

      if @order.fulfil!(actor: current_user, note: note)
        announce_fulfilled(@order)
        redirect_to fulfilment_order_path(@order), notice: "Marked fulfilled."
      elsif @order.user.restriction_reason
        redirect_to fulfilment_order_path(@order), alert: "This order can't be fulfilled because the buyer is suspended or banned on Hackatime."
      elsif !@order.fulfillable_by?(current_user)
        redirect_to fulfilment_order_path(@order), alert: "Only an admin can fulfil a card grant by hand."
      else
        redirect_to fulfilment_order_path(@order), alert: "Only a waiting or approved order can be fulfilled."
      end
    end

    def buyer_note
      note = params.expect(shop_order: [ :external_note ])[:external_note]
      changed = @order.external_note
      unless @order.buyer_note!(note, actor: current_user)
        alert = @order.errors.full_messages.to_sentence.presence || "Only a fulfilled order's note can be changed here."
        return redirect_to fulfilment_order_path(@order), alert: alert
      end

      Notices.order_note(@order) if @order.external_note.present? && @order.external_note != changed
      redirect_to fulfilment_order_path(@order), notice: "Note to the buyer saved."
    end

    def approve
      transition(@order.approve!(actor: current_user), "Approved.",
                 admin_approval_alert ||
                 "Only a waiting or held order with a shipping address, from a verified, unrestricted buyer, " \
                 "can be approved.")
    end

    def send_card_grant
      sent = @order.send_card_grant!(actor: current_user, unclear: params[:unclear] == "1")
      transition(sent, "The card grant is queued to send to HCB.", "This card grant can't be sent now. Check its status.")
    end

    def confirm_card_grant
      confirmed = @order.confirm_card_grant!(actor: current_user)
      Notices.card_grant_sent(@order, topped_up: @order.card_grant_payout.amount_before_cents.present?) if confirmed
      transition(confirmed, "Marked as sent.", "This card grant's status has already changed.")
    end

    def bulk_approve
      ids = Array(params[:order_ids]).compact_blank.uniq.first(BULK_LIMIT)
      return redirect_back_or_to fulfilment_root_path, alert: "Tick at least one order." if ids.empty?

      orders = ShopOrder.where(id: ids).order(:id)
      orders = orders.where.not(user_id: current_user.id) unless current_user.super_admin?
      approved = orders.count do |order|
        order.approve!(actor: current_user).tap { |done| ShopTransactionJob.perform_later(order.id) if done }
      end
      skipped = ids.size - approved
      notice = "Approved #{approved} #{'order'.pluralize(approved)}."
      if skipped.positive?
        notice += " #{skipped} skipped: only waiting or held orders from verified, unrestricted buyers can be " \
                  "approved, never your own, and held stickers need an address on file. " \
                  "Some card grants need an admin."
      end
      redirect_back_or_to fulfilment_root_path, notice: notice
    end

    def bulk_fulfil
      ids = Array(params[:order_ids]).compact_blank.uniq.first(BULK_LIMIT)
      return redirect_back_or_to fulfilment_root_path, alert: "Tick at least one order." if ids.empty?

      orders = ShopOrder.where(id: ids).order(:id)
      orders = orders.where.not(user_id: current_user.id) unless current_user.super_admin?
      fulfilled = orders.count do |order|
        done = order.with_lock do
          order.approved? && !order.card_grant? && order.fulfil!(actor: current_user, note: order.external_note)
        end
        announce_fulfilled(order) if done
        done
      end
      skipped = ids.size - fulfilled
      notice = "Fulfilled #{fulfilled} #{'order'.pluralize(fulfilled)}."
      if skipped.positive?
        notice += " #{skipped} skipped: only approved orders can be fulfilled, and never your own."
        notice += " Card grants can't be bulk fulfilled because HCB sends them automatically." if orders.any?(&:card_grant?)
      end
      redirect_back_or_to fulfilment_root_path, notice: notice
    end

    def hold
      reason = params[:reason].to_s.strip
      return redirect_to fulfilment_order_path(@order), alert: "Give a reason for the hold." if reason.empty?

      transition(@order.hold!(actor: current_user, reason: reason), "Put on hold.", "That order can't be put on hold.")
    end

    def release
      transition(@order.release!(actor: current_user), "Released from hold.",
                 admin_approval_alert || "Only a held order with a shipping address can be released.")
    end

    def reject
      note = params.expect(shop_order: [ :external_note ])[:external_note].to_s.strip
      return redirect_to fulfilment_order_path(@order), alert: "Give a reason for the rejection." if note.empty?

      rejected = @order.reject!(actor: current_user, note: note, keep_coins: params[:keep_coins] == "1")
      Notices.order_rejected(@order) if rejected
      transition(rejected, "Rejected.", "That order is already closed.")
    end

    def refund
      note = params.expect(shop_order: [ :external_note ])[:external_note].to_s.strip
      return redirect_to fulfilment_order_path(@order), alert: "Give a reason for the refund." if note.empty?

      if @order.refund!(actor: current_user, note: note, internal_reason: params[:internal_reason].to_s.strip.first(2_000))
        Notices.order_refunded(@order)
        ShopTransactionJob.perform_later(@order.id)
        redirect_to fulfilment_order_path(@order), notice: "Refunded."
      else
        redirect_to fulfilment_order_path(@order), alert: "That order is already closed."
      end
    end

    def reopen
      reason = params[:reason].to_s.strip.first(2_000)
      return redirect_to fulfilment_order_path(@order), alert: "Give a reason for reopening it." if reason.empty?

      transition(@order.reopen!(actor: current_user, reason: reason), "Reopened.", "Only a fulfilled order can be reopened.")
    end

    private

    EXPORT_FILTERS = %i[status region country shop_item_id user_id q].freeze

    def filtered_orders
      orders = ShopOrder.includes(:user, :shop_item)
      orders =
        if params[:status].blank? then orders.where(status: %w[placed approved]).order(:created_at, :id)
        elsif params[:status].in?(ShopOrder.statuses.keys) then orders.where(status: params[:status]).newest_first
        else orders.newest_first
        end
      orders = orders.where(region: params[:region]) if params[:region].in?(ShopItemRegion::LABELS.keys)
      orders = orders.shipping_to(params[:country]) if params[:country].present?
      orders = orders.where(shop_item_id: params[:shop_item_id]) if params[:shop_item_id].present?
      orders = orders.where(user_id: params[:user_id]) if params[:user_id].present?
      return orders if params[:q].blank?

      orders.references(:user).where(
        "shop_orders.item_name ILIKE :t OR users.email ILIKE :t OR users.name ILIKE :t OR " \
        "users.username ILIKE :t OR users.slack_id ILIKE :t",
        t: search_term(params[:q])
      )
    end

    def announce_fulfilled(order)
      Notices.order_fulfilled(order)
      Notification.record!(
        user: order.user, kind: :delivery, subject: order,
        title: "#{order.item_name} was fulfilled!",
        body: order.external_note.presence,
        path: shop_order_path(order)
      )
      ShopTransactionJob.perform_later(order.id)
    end

    def transition(done, notice, alert)
      if done
        ShopTransactionJob.perform_later(@order.id)
        redirect_to fulfilment_order_path(@order), notice: notice
      else
        redirect_to fulfilment_order_path(@order), alert: alert
      end
    end

    # 404, not a redirect: a page you can't open is a page that isn't there.
    def require_fulfiller!
      return if current_user&.can_fulfil?

      raise ActionController::RoutingError, "Not Found"
    end

    def set_order
      @order = ShopOrder.includes(:user, shop_item: :shop_item_sources).find(params[:id])
    end

    def refuse_own_order
      return unless @order.user_id == current_user.id && !current_user.super_admin?

      redirect_to fulfilment_order_path(@order), alert: "Another fulfiller has to handle your own order."
    end

    def admin_approval_alert
      return if current_user.admin? || !(@order.on_hold? || @order.placed?)

      "Only an admin can approve this card grant." if @order.needs_admin_approval?
    end

    def require_card_grant_admin
      return if current_user.admin?

      redirect_to fulfilment_order_path(@order), alert: "Only an admin can send a card grant again or mark it as sent."
    end

    def refuse_unconfirmed_payment
      return unless @order.card_grant_payout&.unconfirmed?

      redirect_to fulfilment_order_path(@order), alert: "HCB hasn't confirmed this order's payment yet."
    end

    # A shipped order that's refunded or reopened hands back coins for an item the buyer keeps.
    def require_admin_once_shipped
      return unless @order.fulfilled? && !current_user.admin?

      redirect_to fulfilment_order_path(@order), alert: "Only an admin can refund or reopen an order that has shipped."
    end
  end
end
