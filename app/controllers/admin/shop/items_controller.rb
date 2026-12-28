# frozen_string_literal: true

module Admin
  module Shop
    class ItemsController < BaseController
      before_action :set_item, only: %i[show edit update destroy restore sale end_sale versions]

      SHOWING = {
        "" => "Everything",
        "featured" => "Featured",
        "gemmed" => "Costs gems",
        "sold_out" => "Sold out",
        "nowhere" => "Priced nowhere",
        "removed" => "Removed"
      }.freeze

      SORTS = {
        "category" => "Category order",
        "name" => "Name, A to Z",
        "cheapest" => "Cheapest first",
        "dearest" => "Dearest first",
        "stock" => "Least stock first",
        "newest" => "Newest first"
      }.freeze

      def index
        @region = params[:region] if ShopItemRegion.regions.key?(params[:region])
        @total = ::ShopItem.live.count
        @items = paginate(sorted(filtered(::ShopItem.with_region_data)), per: 48)
      end

      def show
        @upcoming_sales = @item.shop_sales.upcoming
        @past_sales = @item.shop_sales.over.limit(5)
        @orders = @item.shop_orders.newest_first.limit(20).includes(:user)
      end

      def new
        @item = ::ShopItem.new
        ShopItemRegion.regions.each_key { |key| @item.shop_item_regions.build(region: key) }
      end

      def create
        @item = ::ShopItem.new(item_params)

        if @item.save
          apply_regions!
          AdminAction.record(actor: current_user, target: @item, action: "shop_item.created")
          redirect_to admin_shop_item_path(@item), notice: "Item added to the shop."
        else
          fill_missing_regions
          render :new, status: :unprocessable_content
        end
      end

      def edit
        fill_missing_regions
      end

      # Orders take stock while the form is open, so the save is refused when the stock on record no
      # longer matches what the admin saw.
      def update
        stock_was = params.dig(:shop_item, :stock_was)

        saved = @item.with_lock do
          stock_now = @item.stock
          @item.assign_attributes(item_params)

          if stock_was && stock_now.to_s != stock_was.to_s
            @item.errors.add(:stock, "changed to #{stock_now.nil? ? 'unlimited' : stock_now} while this page was open. " \
                                     "Check it and save again.")
            next false
          end

          next false unless @item.save

          nested_changes = apply_regions!
          @item.record_version!(actor: current_user,
                                diff: @item.tracked_changes.merge(nested_changes))
          true
        end

        if saved
          redirect_to admin_shop_item_path(@item), notice: "Item updated."
        else
          fill_missing_regions
          render :edit, status: :unprocessable_content
        end
      end

      def destroy
        if (campaign = @item.handed_out_by)
          return redirect_to admin_shop_item_path(@item), status: :see_other,
                             alert: "#{campaign.title} uses it as a prize. Unpublish that campaign or change its prize first."
        end

        @item.remove!
        AdminAction.record(actor: current_user, target: @item, action: "shop_item.removed")
        redirect_to admin_shop_items_path, status: :see_other,
                    notice: "Item removed from the shop. It can be restored from its page."
      end

      def restore
        @item.restore!
        AdminAction.record(actor: current_user, target: @item, action: "shop_item.restored")
        redirect_to admin_shop_item_path(@item), notice: "Item restored."
      end

      def sale
        @sale = @item.shop_sales.create!(sale_params)
        @item.record_version!(actor: current_user, diff: { "sale" => { "from" => nil, "to" => @sale.summary } })
        redirect_to admin_shop_item_path(@item),
                    notice: @sale.live? ? "Sale is on." : "Sale scheduled for #{@sale.starts_at.strftime('%d %b %H:%M')}."
      rescue ActiveRecord::RecordInvalid => e
        redirect_to admin_shop_item_path(@item), alert: e.record.errors.full_messages.to_sentence
      end

      def end_sale
        sale = @item.active_sale
        return redirect_to admin_shop_item_path(@item), alert: "No sale is running." if sale.nil?

        sale.update!(ends_at: Time.current)
        @item.record_version!(actor: current_user,
                              diff: { "sale" => { "from" => "#{sale.coins} coins", "to" => "ended" } })
        redirect_to admin_shop_item_path(@item), notice: "Sale ended."
      end

      def versions
        @versions = @item.shop_item_versions.includes(:actor).limit(100)
      end

      private

      def set_item = @item = ::ShopItem.find(params[:id])

      def filtered(items)
        items = items.named_like(search_term(params[:q])) if params[:q].present?
        items = items.where(kind: params[:kind]) if ::ShopItem.kinds.key?(params[:kind])
        items = items.where(tier: params[:tier]) if ::ShopItem.tiers.key?(params[:tier])
        items = items.where(status: params[:status]) if ::ShopItem.statuses.key?(params[:status])
        items = items.sells_in(@region) if @region

        case params[:show]
        when "featured" then items.live.featured
        when "gemmed" then items.live.gemmed
        when "sold_out" then items.live.sold_out
        when "nowhere" then items.live.sold_nowhere
        when "removed" then items.removed
        else items.live
        end
      end

      def sorted(items)
        case params[:sort]
        when "name" then items.order(:name)
        when "newest" then items.order(created_at: :desc, id: :desc)
        when "stock" then items.order(Arel.sql("stock ASC NULLS LAST"), :name)
        when "cheapest" then by_price(items, descending: false)
        when "dearest" then by_price(items, descending: true)
        else items.order(:kind, :tier, :name)
        end
      end

      def by_price(items, descending:)
        ids = items.to_a.sort_by do |item|
          coins = item.list_price(@region)
          [ coins.nil? ? 1 : 0, coins.nil? ? 0 : (descending ? -coins : coins), item.name ]
        end.map(&:id)
        items.in_order_of(:id, ids)
      end

      def item_params
        params.expect(shop_item: [ :name, :tier, :kind, :description, :image, :image_url, :stock, :status,
                                   :featured, :auto_approve, :tutorial_reward, :gem_cost, :fulfilment_instructions,
                                   :card_grant_amount, :merchant_ids_text, :pre_authorization_required,
                                   { shop_item_sources_attributes: [ [ :id, :region, :vendor, :url, :_destroy ] ],
                                     shop_item_options_attributes: [
                                       [ :id, :name, :position, :_destroy,
                                         { shop_option_values_attributes: [ [ :id, :label, :available, :position, :_destroy ] ] } ]
                                     ] } ])
      end

      def sale_params
        params.expect(shop_sale: [ :coins, :label, :starts_at, :ends_at ])
      end

      def apply_regions!
        submitted = params.expect(shop_item: [ { regions: {} } ])[:regions].to_h
        changes = {}

        ShopItemRegion.regions.each_key do |key|
          fields = submitted[key.to_s]
          next if fields.nil?

          row = @item.shop_item_regions.find_or_initialize_by(region: key)
          was = row.available? ? "#{row.hours}h" : row.unavailable_reason

          if fields[:available] == "1"
            hours = fields[:hours].to_i
            if hours < 1
              # A blank/nonsense hours value must not become a free-item offer.
              row.hours = 0
              row.unavailable_reason = "Needs a price before it can be offered"
            else
              row.hours = hours
              row.unavailable_reason = nil
            end
          else
            row.hours ||= 0
            row.unavailable_reason = fields[:reason].presence || "Not offered"
          end

          next if !row.changed? && !row.new_record?

          now = row.available? ? "#{row.hours}h" : row.unavailable_reason
          changes["price_#{key}"] = { "from" => was, "to" => now } unless was == now
          row.save!
        end

        changes.compact
      end

      def fill_missing_regions
        ShopItemRegion.regions.each_key do |key|
          @item.shop_item_regions.build(region: key) if @item.region_row(key).nil?
        end
      end
    end
  end
end
