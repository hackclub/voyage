# frozen_string_literal: true

class ShopItem < ApplicationRecord
  include AttachedMedia
  TIERS = { micro: 0, small: 1, mid: 2, large: 3, flagship: 4, grant: 5 }.freeze

  KINDS = { hardware: 0, tools: 1, computers: 2, fun: 3, grant: 4 }.freeze

  KIND_LABELS = { "hardware" => "Hardware", "tools" => "Tools & kit",
                  "computers" => "Computers", "fun" => "Fun stuff",
                  "grant" => "Grants" }.freeze

  enum :tier, TIERS, validate: true
  enum :kind, KINDS, validate: true, prefix: :kind
  # campaign_only items never list in the shop; campaigns hand them out as step and finish prizes.
  enum :status, { active: 0, unavailable: 1, hidden: 2, campaign_only: 3 }, validate: true

  has_many :shop_item_regions, dependent: :destroy, inverse_of: :shop_item
  has_many :shop_item_sources, dependent: :destroy, inverse_of: :shop_item
  has_many :shop_item_options, -> { order(:position) }, dependent: :destroy,
           inverse_of: :shop_item
  has_many :shop_sales, dependent: :destroy, inverse_of: :shop_item
  has_many :shop_orders, dependent: :restrict_with_error
  has_many :saved_shop_items, dependent: :delete_all
  has_many :shop_item_versions, -> { newest_first }, dependent: :delete_all,
           inverse_of: :shop_item

  has_one_attached :image do |attachable|
    attachable.variant :card, resize_to_limit: [ 800, 800 ], format: :webp, preprocessed: :image_resizable?
  end

  accepts_nested_attributes_for :shop_item_sources, allow_destroy: true,
                                reject_if: ->(attrs) { attrs["vendor"].blank? || attrs["url"].blank? }
  accepts_nested_attributes_for :shop_item_options, allow_destroy: true,
                                reject_if: ->(attrs) { attrs["name"].blank? }

  # Removed items stay on record for their orders and versions; nobody but admins sees them.
  scope :live, -> { where(deleted_at: nil) }
  scope :removed, -> { where.not(deleted_at: nil) }
  scope :listed, -> { live.where.not(status: %i[hidden campaign_only]) }
  scope :purchasable, -> { where(tutorial_reward: false) }

  STATUS_TONES = { "active" => :green, "unavailable" => :red, "hidden" => :neutral, "campaign_only" => :grape }.freeze

  def status_tone = STATUS_TONES.fetch(status)

  # The tutorial reward is only on the shelf for someone who finished the tutorial and hasn't claimed it.
  def self.listed_for(user)
    user&.tutorial_reward_available? ? listed : listed.purchasable
  end

  def self.saved_by(user, region:)
    listed_for(user).joins(:saved_shop_items).where(saved_shop_items: { user_id: user.id })
                    .order("saved_shop_items.created_at DESC").with_region_data
                    .select { |item| item.region_row(region)&.available? }
  end
  scope :featured_first, -> { order(featured: :desc) }
  scope :gemmed_first, -> { order(Arel.sql("shop_items.gem_cost > 0 DESC")) }
  scope :with_region_data, -> { includes(:shop_item_regions, :shop_sales, image_attachment: AttachedMedia::DISPLAY_PRELOAD) }

  scope :named_like, ->(term) { where("name ILIKE :t OR description ILIKE :t", t: term) }
  scope :featured, -> { where(featured: true) }
  scope :gemmed, -> { where(gem_cost: 1..) }
  scope :sold_out, -> { where(stock: 0) }
  scope :sells_in, lambda { |region|
    where(id: ShopItemRegion.where(region: region, unavailable_reason: nil).select(:shop_item_id))
  }
  scope :sold_nowhere, lambda {
    where.not(id: ShopItemRegion.where(unavailable_reason: nil).select(:shop_item_id))
  }

  validates :name, presence: true, length: { maximum: 120 }
  validates :tutorial_reward, uniqueness: { conditions: -> { where(tutorial_reward: true) },
                                            message: "is already set on another item" }, if: :tutorial_reward?
  validates :stock, numericality: { greater_than_or_equal_to: 0, only_integer: true },
            allow_nil: true
  validates :gem_cost, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100,
                                       only_integer: true }
  # No SVG: it can execute scripts when served from this origin (stored XSS).
  IMAGE_TYPES = %w[image/png image/jpeg image/gif image/webp image/avif].freeze
  IMAGE_MAX_BYTES = 5.megabytes

  validates_attached_media :image, types: IMAGE_TYPES, max_bytes: IMAGE_MAX_BYTES,
                           type_message: "must be an image (PNG, JPEG, GIF, WebP or AVIF)",
                           size_message: "must be smaller than %{mb}MB"
  validate :image_url_must_be_local

  MERCHANT_ID_FORMAT = /\A[A-Za-z0-9]{1,30}\z/

  validate :card_grant_must_be_complete, if: -> {
    card_grant_cents_changed? || merchant_ids_changed? || pre_authorization_required_changed? || @card_grant_amount_invalid
  }

  def kind_label = KIND_LABELS.fetch(kind, kind.to_s.humanize)

  UNPICTURED = "/shop/no-image.webp"
  TUTORIAL_PICTURE = "/shop/tutorial-stickers.webp"

  def image_resizable? = resizable_attachment?(:image)

  def picture
    return attachment_for_display(:image, :card) if image.attachment&.persisted?
    return image_url if local_image_present?
    return TUTORIAL_PICTURE if tutorial_reward?

    UNPICTURED
  end

  def pictured? = image.attachment&.persisted? || local_image_present? || tutorial_reward?

  def region_row(region)
    shop_item_regions.find { |row| row.region == region.to_s }
  end

  # The tutorial stickers cost exactly what finishing the tutorial pays, in every region.
  TUTORIAL_PRICE = LedgerEntry::COIN_VALUES.fetch("onboarding_completed")

  # Nil when unavailable: no row (not offered) or a row with a ban verdict.
  def price_in(region)
    row = region_row(region)
    return nil if row.nil? || !row.available?
    return TUTORIAL_PRICE if tutorial_reward?

    active_sale ? active_sale.coins : self.class.coins_for_hours(row.hours)
  end

  def available_regions = shop_item_regions.select(&:available?).map(&:region)

  def cheapest_price
    rows = shop_item_regions.select(&:available?)
    return nil if rows.empty?
    return TUTORIAL_PRICE if tutorial_reward?
    return active_sale.coins if active_sale

    rows.map { |row| self.class.coins_for_hours(row.hours) }.min
  end

  def list_price(region = nil)
    region.present? ? price_in(region) : cheapest_price
  end

  # Hours of approved work the region's price comes to: the high end with no devlogs, the low end if a
  # devlog is written and approved at every opening.
  def hour_range(region)
    return nil if tutorial_reward?

    coins = price_in(region)
    return nil if coins.nil?

    self.class.hours_for_coins(coins, devlogs: true)..self.class.hours_for_coins(coins)
  end

  def hours_in(region)
    coins = price_in(region)
    ((self.class.hours_for_coins(coins, devlogs: true) + self.class.hours_for_coins(coins)) / 2.0).round
  end

  def self.hours_for_coins(coins, devlogs: false)
    per_hour = COINS_PER_HOUR
    per_hour += Devlog::COINS_PER_HOUR if devlogs
    (coins / per_hour).ceil
  end

  def hour_estimate(region)
    range = hour_range(region)
    return nil if range.nil?

    "~#{[ range.min, range.max ].uniq.join('–')} #{'hour'.pluralize(range.max)} of work"
  end

  def gemmed? = gem_cost.positive?

  COINS_PER_HOUR = 6.5

  # Rounds down, never up, so a price never asks for a coin never quoted.
  def self.coins_for_hours(hours) = (hours * COINS_PER_HOUR).floor

  # Enabled sales can't overlap, so at most one matches.
  def active_sale(at: Time.current)
    return @active_sale if defined?(@active_sale) && @active_sale_at == at

    @active_sale_at = at
    @active_sale = shop_sales.select { |sale| sale.live?(at: at) }.max_by(&:created_at)
  end

  def removed? = deleted_at.present?

  def remove! = update!(deleted_at: Time.current)

  # The published campaign that gives this item as its finish reward or a step prize, if any.
  def handed_out_by
    Campaign.published.where(reward_item_id: id)
            .or(Campaign.published.where(id: CampaignStep.where(prize_item_id: id).select(:campaign_id)))
            .first
  end

  def restore! = update!(deleted_at: nil)

  def unlimited_stock? = stock.nil?

  def in_stock?(quantity = 1)
    unlimited_stock? || stock >= quantity
  end

  # Returns false (doesn't raise) so the caller can show a message, not a 500.
  def take_from_stock!(quantity)
    return true if unlimited_stock?

    affected = self.class.where(id: id).where("stock >= ?", quantity)
                      .update_all([ "stock = stock - ?", quantity ])
    reload
    affected == 1
  end

  def return_to_stock!(quantity)
    return if unlimited_stock?

    self.class.where(id: id).update_all([ "stock = stock + ?", quantity ])
    reload
  end

  def record_version!(actor:, diff:)
    shop_item_versions.create!(actor: actor, diff: diff) if diff.present?
  end

  def tracked_changes = saved_changes.slice(:name, :tier, :kind, :description, :image_url,
                                            :stock, :status, :featured, :gem_cost,
                                            :fulfilment_instructions, :card_grant_cents, :merchant_ids,
                                            :pre_authorization_required)

  def card_grant? = card_grant_cents.present?

  # With neither, HCB lets the card be spent anywhere.
  def card_grant_restricted? = merchant_ids.any? || pre_authorization_required?

  # Dollars as typed on the item form.
  def card_grant_amount
    return @card_grant_amount if defined?(@card_grant_amount)

    format("%.2f", card_grant_cents / 100r) if card_grant_cents
  end

  def card_grant_amount=(text)
    @card_grant_amount = text.to_s.strip.delete_prefix("$").delete(",")
    cents = BigDecimal(@card_grant_amount, exception: false)&.*(100)
    @card_grant_amount_invalid = @card_grant_amount.present? && !(cents&.finite? && cents.frac.zero?)
    self.card_grant_cents = (cents.to_i if cents && !@card_grant_amount_invalid)
  end

  def merchant_ids_text = merchant_ids.join("\n")

  def merchant_ids_text=(text)
    self.merchant_ids = text.to_s.split(/[\s,]+/).compact_blank.uniq
  end

  # Rendered markdown flattened to text, cached per version since every card on the shop page shows it.
  def blurb
    return "" if description.blank?

    Rails.cache.fetch([ "shop-item-blurb", cache_key_with_version ]) do
      CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(MarkdownText.render(description))).squish
    end
  end

  private

  def card_grant_must_be_complete
    if @card_grant_amount_invalid
      errors.add(:card_grant_amount, "must be in dollars and cents, like 25.00")
    elsif card_grant? && !card_grant_cents.between?(1, CardGrant::MAX_CENTS)
      errors.add(:card_grant_amount, "must be more than $0 and at most #{CardGrant.dollars(CardGrant::MAX_CENTS)}")
    elsif card_grant? && !card_grant_restricted?
      errors.add(:merchant_ids_text, "can't be blank unless pre-authorization is on.")
    elsif merchant_ids.any? && !card_grant?
      errors.add(:card_grant_amount, "can't be blank while there are merchant IDs.")
    elsif pre_authorization_required? && !card_grant?
      errors.add(:card_grant_amount, "can't be blank while pre-authorization is on.")
    end
    if (invalid = merchant_ids.find { !it.match?(MERCHANT_ID_FORMAT) })
      errors.add(:merchant_ids_text, "can't include #{invalid.truncate(40)}. It isn't a valid merchant ID.")
    end
  end

  # Same-origin path only; a scheme or leading `//` means another host, blocked by CSP.
  def local_image_url?
    url = image_url.to_s.strip
    url.start_with?("/") && !url.start_with?("//")
  end

  def local_image_present?
    return false unless local_image_url?

    path = Rails.public_path.join(image_url.strip.delete_prefix("/")).expand_path
    path.to_s.start_with?(Rails.public_path.to_s) && path.file?
  end

  def image_url_must_be_local
    return if image_url.blank? || local_image_url?

    errors.add(:image_url, "must be a path on this site, like /shop/pico.webp. " \
                           "Attach a picture to upload one.")
  end
end
