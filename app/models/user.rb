# frozen_string_literal: true

class User < ApplicationRecord
  include Hours

  HACKATIME_BANNED_LEVEL = "red"
  HACKATIME_TRUST_RECHECK = 1.hour

  # restrict_with_error: nothing here is ever hard-deleted, so a cascade can't erase a submission, ledger entry, or audit trail.
  has_many :projects, dependent: :restrict_with_error
  has_many :hackatime_links, through: :projects
  has_many :ledger_entries, dependent: :restrict_with_error
  has_many :devlogs, dependent: :restrict_with_error
  has_many :badges, dependent: :restrict_with_error
  has_many :unlocks, dependent: :restrict_with_error
  has_many :activity_days, -> { order(:on) }, dependent: :destroy, inverse_of: :user
  has_many :visit_days, dependent: :delete_all
  has_many :coding_days, dependent: :delete_all
  has_many :review_skips, dependent: :delete_all
  has_many :admin_actions, as: :target, dependent: :restrict_with_error
  has_many :authored_admin_actions, class_name: "AdminAction", foreign_key: :actor_id,
           dependent: :restrict_with_error, inverse_of: :actor

  has_many :former_usernames, dependent: :restrict_with_error

  belongs_to :referrer, class_name: "User", optional: true, inverse_of: :referrals
  has_many :referrals, class_name: "User", foreign_key: :referrer_id, dependent: :nullify, inverse_of: :referrer

  has_many :shop_orders, dependent: :restrict_with_error
  has_many :saved_shop_items, dependent: :delete_all

  has_many :campaign_enrollments, dependent: :destroy
  has_many :fish_catches, dependent: :destroy
  has_many :arcade_runs, dependent: :delete_all
  has_many :arcade_plays, dependent: :delete_all
  has_many :shell_entries, dependent: :delete_all
  has_many :message_boats, dependent: :destroy
  has_many :message_boat_likes, dependent: :destroy
  has_many :removed_message_boats, class_name: "MessageBoat", foreign_key: :removed_by_id, inverse_of: :removed_by,
                                   dependent: :nullify
  has_many :message_boat_reports, dependent: :delete_all
  has_many :map_chat_messages, dependent: :delete_all
  has_one :tbh_game, dependent: :destroy
  acts_as_follower
  acts_as_followable
  acts_as_liker
  acts_as_mentionable
  has_many :follows, as: :follower, dependent: :destroy
  has_many :follower_follows, class_name: "Follow", as: :followable, dependent: :destroy
  has_many :likes, as: :liker, dependent: :destroy

  has_many :profile_comments, dependent: :destroy
  has_many :notifications, dependent: :destroy
  has_many :staff_messages, dependent: :destroy
  has_many :loops_events, dependent: :delete_all
  has_many :funnel_events, dependent: :delete_all
  has_many :circuit_memberships, dependent: :restrict_with_error
  has_many :circuit_invitations, foreign_key: :invitee_id, dependent: :destroy, inverse_of: :invitee
  has_many :sent_circuit_nudges, class_name: "CircuitNudge", foreign_key: :sender_id, dependent: :delete_all,
           inverse_of: :sender
  has_many :received_circuit_nudges, class_name: "CircuitNudge", foreign_key: :recipient_id, dependent: :delete_all,
           inverse_of: :recipient
  has_many :authored_profile_comments, class_name: "ProfileComment", foreign_key: :author_id,
           dependent: :destroy, inverse_of: :author
  has_many :guestbook_stickers, dependent: :destroy
  has_many :placed_guestbook_stickers, class_name: "GuestbookSticker", foreign_key: :placer_id,
           dependent: :destroy, inverse_of: :placer
  has_many :sticker_grants, dependent: :destroy
  has_many :authored_devlog_comments, class_name: "DevlogComment", foreign_key: :author_id,
           dependent: :destroy, inverse_of: :author
  has_many :authored_review_comments, class_name: "ReviewComment", foreign_key: :author_id,
           dependent: :destroy, inverse_of: :author

  include StoredShareCard

  has_one_attached :avatar

  encrypts :hackatime_access_token
  encrypts :hackatime_refresh_token
  encrypts :lapse_access_token
  encrypts :slack_user_token
  encrypts :hca_access_token

  validates :hca_id, presence: true, uniqueness: true

  normalizes :username, with: ->(name) { Usernames.normalize(name) }

  validates :username, format: { with: Usernames::FORMAT,
                                 message: "can only use letters, digits, hyphens and underscores, " \
                                          "and has to start with a letter or a digit" },
                       length: { in: Usernames::MIN_LENGTH..Usernames::MAX_LENGTH },
                       uniqueness: true, allow_nil: true
  validates :username, presence: true, on: %i[first_project_step rename]
  validate :username_is_not_spoken_for

  enum :role, { participant: 0, reviewer: 1, admin: 2, super_admin: 3, fulfiller: 4 },
       prefix: :role, validate: true, default: :participant

  scope :admins, -> { where(role: [ :admin, :super_admin ]) }
  scope :reviewers, -> { where(role: [ :reviewer, :admin, :super_admin ]) }
  # SQL forms of hidden_from_public? and profile_visible?.
  scope :in_good_standing, -> {
    where(suspended_at: nil)
      .where("users.hackatime_trust_level IS DISTINCT FROM ? OR users.hackatime_ban_overridden_at IS NOT NULL",
             HACKATIME_BANNED_LEVEL)
  }
  scope :publicly_visible, -> { in_good_standing.where.not(username: nil) }
  scope :on_leaderboards, -> { publicly_visible.where(leaderboard_hidden: false).where.not(role: :super_admin) }

  TUTORIAL_ITEM_IDS_SQL = "SELECT shop_items.id FROM shop_items WHERE shop_items.tutorial_reward"

  # SQL form of spendable_coins.
  def self.spendable_coins_sql
    returned = ShopOrder.statuses.values_at(*ShopOrder::RETURNED_STATUSES)
    available = sanitize_sql_array([ <<~SQL.squish, { returned: returned, tutorial: ShopItem::TUTORIAL_PRICE } ])
      ((SELECT COALESCE(SUM(ledger_entries.coins), 0) FROM ledger_entries WHERE ledger_entries.user_id = users.id)
      - (SELECT COALESCE(SUM(shop_orders.total_coins), 0) FROM shop_orders
         WHERE shop_orders.user_id = users.id AND (shop_orders.status NOT IN (:returned) OR shop_orders.coins_kept)
           AND shop_orders.shop_item_id NOT IN (#{TUTORIAL_ITEM_IDS_SQL}))
      - CASE WHEN users.tutorial_reward_declined_at IS NOT NULL OR EXISTS (
          SELECT 1 FROM shop_orders WHERE shop_orders.user_id = users.id
            AND shop_orders.shop_item_id IN (#{TUTORIAL_ITEM_IDS_SQL})) THEN :tutorial ELSE 0 END)
    SQL
    extras = LedgerEntry.sum_of_kinds_sql(LedgerEntry::EXTRA_KINDS)
    shipping = LedgerEntry.sum_of_kinds_sql(LedgerEntry::SHIPPING_KINDS)
    over = "(SELECT GREATEST(#{extras} - FLOOR(#{shipping} * #{LedgerEntry::EXTRAS_PERCENT} / 100.0)::integer, 0) " \
           "FROM ledger_entries WHERE ledger_entries.user_id = users.id)"
    Arel::Nodes::Grouping.new(Arel.sql("#{available} - LEAST(#{over}, GREATEST(#{available}, 0))"))
  end

  scope :in_debt, -> { where(spendable_coins_sql.lt(0)) }
  scope :with_spendable_coins, -> { select(spendable_coins_sql.as("selected_spendable_coins")) }

  enum :onboarding_step, { character: 0, first_project: 2, done: 3 },
       prefix: :onboarding, validate: true, default: :character

  with_options on: :character_step do
    validates :experience_level, inclusion: { in: Onboarding::EXPERIENCE_LEVELS.keys }
    validates :portrait, inclusion: { in: Onboarding::PORTRAITS }
  end

  # Onboarding sessions from before the rename can still hold "india".
  normalizes :shop_region, with: ->(value) { value == "india" ? "south_asia" : value.presence }
  validates :shop_region, inclusion: { in: ShopItemRegion::LABELS.keys }, allow_nil: true

  validates :guild, inclusion: { in: Onboarding::GUILD_NAMES }, allow_nil: true
  validates :tagline, length: { maximum: 120 }
  validates :phone, length: { maximum: 50 }
  # Each key has a .profile-card--<key> rule carrying the fill and text colours.
  CARD_COLORS = {
    "sky" => "Pearl aqua", "gold" => "Light gold", "straw" => "Straw gold", "eggshell" => "Eggshell",
    "green" => "Jungle green", "pink" => "Fuchsia", "grape" => "Blue violet", "blue" => "Azure",
    "ink" => "Dark amethyst"
  }.freeze
  validates :card_color, inclusion: { in: CARD_COLORS.keys }
  validates :profile_frame, inclusion: { in: ProfileFrames::KEYS }, allow_nil: true
  validate :profile_frame_is_unlocked
  normalizes :profile_frame, with: ->(value) { value.presence }
  # Each name is a region mark under app/assets/images/landing; the profile card shows it faintly behind the text.
  SIGILS = %w[merino-fields pyrospokes quicksand-island mount-blair ferris-city voyager].freeze
  validates :sigil, inclusion: { in: SIGILS }, allow_nil: true
  normalizes :slack_id, with: ->(value) { value.presence }
  validates :slack_id, uniqueness: true, allow_nil: true
  validates :bio, length: { maximum: 2000 }

  before_create { self.guild ||= Onboarding.random_guild }

  before_create { self.portrait ||= Onboarding::PORTRAITS.sample }

  before_create { self.sigil ||= SIGILS.sample }

  after_update :record_admin_edit

  after_commit -> { SlackChannelJoinJob.perform_later(user_id: id) },
               if: -> { saved_change_to_slack_id? && slack_id.present? && Rails.application.config.slack.join_channel_ids.any? }

  after_commit :sync_hackatime_notice!,
               if: -> { saved_change_to_hackatime_access_token? || saved_change_to_hackatime_token_expires_at? }

  def self.from_omniauth(auth)
    hca_id = auth.uid.presence or raise ArgumentError, "Hack Club Auth returned no uid"
    raw = auth.dig(:extra, :raw_info) || {}

    user = find_or_initialize_by(hca_id: hca_id)
    user.email = auth.dig(:info, :email).presence || raw["email"].presence || user.email
    user.name  = auth.dig(:info, :name).presence  || raw["name"].presence  || user.name

    if (slack_id = raw["slack_id"].presence)
      if where(slack_id: slack_id).where.not(id: user.id).exists?
        Rails.logger.warn("[auth] slack_id #{slack_id} already belongs to another user")
      else
        user.slack_id = slack_id
      end
    end
    user.verification_status = raw["verification_status"] if raw.key?("verification_status")
    user.ysws_eligible = ActiveModel::Type::Boolean.new.cast(raw["ysws_eligible"]) || false if raw.key?("ysws_eligible")

    token = auth.dig(:credentials, :token)
    identity = HackClubAuth::Me.fetch(token)

    # Never rendered outside the admin area — participants are minors.
    user.birthday = birthday_from(raw["birthdate"]) if raw["birthdate"].present?

    user.first_name = identity&.dig("first_name").presence || auth.dig(:info, :first_name).presence || raw["given_name"].presence ||
                      user.first_name
    user.last_name = identity&.dig("last_name").presence || auth.dig(:info, :last_name).presence || raw["family_name"].presence ||
                     user.last_name

    # Whole address or nothing: carrying one old line into a new address ships parcels to a mix of the two.
    address = address_from(raw["address"])
    if address.present?
      user.address_line_1 = address[:line_1]
      user.address_line_2 = address[:line_2]
      user.city = address[:city]
      user.state = address[:state]
      user.postal_code = address[:postal_code]
      user.country = address[:country]
    end

    user.hca_access_token = token if token.present?
    user.verification_checked_at = Time.current if raw.key?("verification_status")
    user.assign_hca_profile(identity)

    # Provider updates are nobody's admin action, even when an admin is re-signing in.
    Current.set(actor: nil) { user.save! }
    user.fill_waiting_addresses!
    user.settle_waiting_orders!
    user.sync_identity_notice!
    user.sync_hackatime_notice!
    user
  end

  def self.birthday_from(value)
    Date.iso8601(value.to_s)
  rescue Date::Error, TypeError
    nil
  end
  private_class_method :birthday_from

  def self.address_from(value)
    address = value.is_a?(String) ? parsed_json(value) : value
    return nil unless address.is_a?(Hash)

    address = address.with_indifferent_access
    lines = address[:street_address].to_s.split("\n").map(&:strip).reject(&:blank?)

    { line_1: lines.first.presence, line_2: lines[1..]&.join(", ").presence,
      city: address[:locality].presence, state: address[:region].presence,
      postal_code: address[:postal_code].presence, country: address[:country].presence }
      .compact
  end
  private_class_method :address_from

  def self.parsed_json(value)
    JSON.parse(value)
  rescue JSON::ParserError
    nil
  end
  private_class_method :parsed_json

  def admin? = role_admin? || role_super_admin?

  def super_admin? = role_super_admin?

  def can_review? = role_reviewer? || admin?

  def can_fulfil? = role_fulfiller? || admin?

  # Deliberately not grantable to a plain admin — limits the blast radius of one compromised admin account.
  def can_assign_roles? = super_admin?

  def can_review_own_work? = super_admin?

  def can_start_projects? = can_earn?

  # Aged-out accounts keep what they have and can still spend it, but earn nothing new.
  def can_earn? = !aged_out? && !suspended?

  def identity_verified? = ysws_eligible?

  def verification_pending? = verification_status == "pending"

  def verification_ineligible? = verification_status == "ineligible"

  # Wider than identity_verified?: Hack Club Auth drops ysws_eligible at 19, and an aged-out member
  # still spends what they earned before.
  def id_verified? = identity_verified? || verification_status == "verified"

  def initial_order_status = id_verified? ? :placed : :awaiting_verification

  SUSPENDED_HOLD_REASON = "The buyer's account is suspended."
  HACKATIME_HOLD_REASON = "Hackatime banned the buyer."

  def restriction_reason
    if suspended?
      SUSPENDED_HOLD_REASON
    elsif hackatime_restricted?
      HACKATIME_HOLD_REASON
    end
  end

  # A user can be both suspended and Hackatime-banned, so orders held for either wait until neither applies.
  # Returns how many orders were released.
  def release_restriction_holds!(actor: nil, announce: false)
    return 0 if restriction_reason

    held = shop_orders.on_hold.where(hold_reason: [ SUSPENDED_HOLD_REASON, HACKATIME_HOLD_REASON ], held_by_id: nil)
    held.to_a.count do |order|
      order.release!(actor: actor, announce: announce).tap { |done| ShopTransactionJob.perform_later(order.id) if done }
    end
  end

  # Nil when an order may be placed. A pending ID still orders, held as awaiting verification;
  # the tutorial stickers also wait for an ID not yet submitted, so new members can finish the tutorial.
  def order_refusal(tutorial: false)
    return "Your account is restricted. You can't order from the shop." if restriction_reason
    return nil if id_verified? || verification_pending?
    if verification_ineligible?
      return "Hack Club Auth marked your account as not eligible. You can't order prizes."
    end
    return nil if tutorial

    "You need to verify your identity with Hack Club Auth before you can order prizes."
  end

  # `announce: false` is for a caller that sends one message covering every held order.
  def hold_open_orders!(reason, statuses: %w[placed approved awaiting_verification], announce: true)
    shop_orders.where(status: statuses).to_a.count do |order|
      order.hold!(actor: nil, reason: reason, announce: announce)
           .tap { |held| ShopTransactionJob.perform_later(order.id) if held }
    end
  end

  # The weekly recheck; sign-in also refreshes these through the OIDC claims.
  def refresh_verification!
    return false if hca_access_token.blank?

    identity = HackClubAuth::Me.fetch!(hca_access_token)
    apply_verification!(status: identity["verification_status"], eligible: identity["ysws_eligible"])
    true
  rescue HackClubAuth::Me::Unauthorized
    update_columns(hca_access_token: nil)
    false
  rescue HackClubAuth::Me::Error => e
    Rails.logger.warn("[hca] verification refresh for user #{id} failed: #{e.message}")
    false
  end

  def refresh_profile_name!
    return :reauth if hca_access_token.blank?

    identity = HackClubAuth::Me.fetch!(hca_access_token)
    return :reauth unless identity["id"].to_s == hca_id && identity["last_name"].present?

    names = { first_name: identity["first_name"].presence || first_name, last_name: identity["last_name"] }
    names[:name] = [ names[:first_name], names[:last_name] ].compact_blank.join(" ")
    assign_attributes(names)
    return :unchanged unless changed?

    Current.set(actor: nil) { save! }
    :updated
  rescue HackClubAuth::Me::Unauthorized
    :reauth
  rescue HackClubAuth::Me::Error
    :unavailable
  end

  # Columns only: a provider refresh must not fail on an unrelated validation, and is nobody's admin edit.
  def apply_verification!(status:, eligible:)
    attributes = { verification_checked_at: Time.current }
    attributes[:verification_status] = status if status.present?
    attributes[:ysws_eligible] = ActiveModel::Type::Boolean.new.cast(eligible) || false unless eligible.nil?
    update_columns(attributes)
    settle_waiting_orders!
    sync_identity_notice!
  end

  # One identity prompt in the bell until Hack Club Auth verifies the member, then it is removed.
  def sync_identity_notice!
    if identity_verified?
      notifications.identity.destroy_all
    elsif onboarded?
      text = identity_notice_text
      notice = notifications.identity.first
      if notice
        notice.update!(text) if notice.title != text[:title]
      else
        Notification.record!(user: self, kind: :identity, path: Rails.application.config.hack_club_auth.base_url, **text)
      end
    end
  end

  def identity_notice_text
    if ship_override?
      { title: "We're still verifying your identity", body: "An organizer has cleared you to ship in the meantime." }
    else
      { title: "We need to verify your identity before we can ship prizes", body: "It usually takes 1 to 2 days." }
    end
  end

  # Orders held for an ID move on once Hack Club Auth has an answer, and only then.
  def settle_waiting_orders!
    if verification_ineligible?
      # Orders still on their placement hold would move to awaiting verification once released, so they go too.
      waiting = shop_orders.awaiting_verification
                           .or(shop_orders.on_hold.where(hold_reason: [ ShopOrder::NO_HACKATIME, ShopOrder::NO_ADDRESS ],
                                                         held_by_id: nil))
      waiting.find_each do |order|
        if order.reject!(actor: nil, note: "Hack Club Auth couldn't verify you as eligible.")
          Notices.order_rejected(order)
          ShopTransactionJob.perform_later(order.id)
        end
      end
      hold_open_orders!("Hack Club Auth marked the buyer ineligible.", statuses: %w[placed approved])
    elsif id_verified?
      shop_orders.awaiting_verification.find_each do |order|
        ShopAutoApproveJob.perform_later(order.id) if order.verification_cleared!
      end
    end
  end

  # Two capitals with no dot ("AB") count as initials; "Li" and "Ng" don't.
  def last_name_incomplete?
    return false if last_name_override?

    name = last_name.to_s.strip
    letters = name.delete(". ")
    return true if name.length == 1

    letters.length.between?(1, 3) && (name.include?(".") || letters.match?(/\A\p{Lu}{2}\z/))
  end

  # Aged-out members can't create projects, so whatever they own they started before and may still ship.
  def can_ship? = !suspended? && (identity_verified? || ship_override?) && !last_name_incomplete?

  def suspended? = suspended_at.present?

  API_KEY_PREFIX = "voy_"

  def self.api_key_digest(key) = OpenSSL::Digest::SHA256.hexdigest(key)

  def self.find_by_api_key(key)
    find_by(api_key_digest: api_key_digest(key)) if key.to_s.start_with?(API_KEY_PREFIX)
  end

  # Only the digest is stored, so the returned key can't be read back later.
  def regenerate_api_key!
    key = API_KEY_PREFIX + SecureRandom.base58(32)
    update_columns(api_key_digest: self.class.api_key_digest(key), api_key_created_at: Time.current)
    key
  end

  def revoke_api_key! = update_columns(api_key_digest: nil, api_key_created_at: nil)

  def api_key? = api_key_digest.present?

  def can_be_viewed_as? = !can_review? && !can_fulfil? && !suspended?

  SESSION_LIFETIME = 30.days

  def self.from_session(session)
    user = find_by(id: session[:user_id])
    return nil if user.nil?

    signed_in_at = session[:signed_in_at]
    return nil if session[:session_version] != user.session_version
    return nil if signed_in_at.nil? || Time.zone.at(signed_in_at) < SESSION_LIFETIME.ago

    user
  end

  def stamp_session(session)
    session[:session_version] = session_version
    session[:signed_in_at] = Time.current.to_i
  end

  # Signs this account out of every browser holding one of its sessions.
  def end_sessions! = self.class.where(id: id).update_all("session_version = session_version + 1")

  def suspend!(reason: nil)
    update_columns(suspended_at: Time.current, suspension_reason: reason.presence)
    close_cable_connections
    circuit&.leave!(self)
    Notices.account_suspended(self, orders_held: hold_open_orders!(restriction_reason, announce: false))
  end

  # A member still banned by Hackatime is still restricted, so their orders stay held.
  def unsuspend!(actor: nil)
    with_lock do
      return false unless suspended?

      update_columns(suspended_at: nil, suspension_reason: nil)
    end
    Notices.account_unsuspended(self, orders_released: release_restriction_holds!(actor: actor))
    true
  end

  def slack_drops_disabled? = slack_drops_disabled_at.present?

  def hackatime_banned? = hackatime_trust_level == HACKATIME_BANNED_LEVEL

  def hackatime_ban_overridden? = hackatime_ban_overridden_at.present?

  def hackatime_restricted? = hackatime_banned? && !hackatime_ban_overridden?

  def hackatime_trust_stale?
    hackatime_connected? &&
      (hackatime_trust_checked_at.nil? || hackatime_trust_checked_at < HACKATIME_TRUST_RECHECK.ago)
  end

  # An override covers one ban; once Hackatime lifts it, a later ban needs a fresh decision.
  def record_hackatime_trust!(level)
    return if level.blank?

    attributes = { hackatime_trust_level: level, hackatime_trust_checked_at: Time.current }
    attributes[:hackatime_ban_overridden_at] = nil unless level == HACKATIME_BANNED_LEVEL
    newly_banned = level == HACKATIME_BANNED_LEVEL && !hackatime_banned?
    ban_lifted = level != HACKATIME_BANNED_LEVEL && hackatime_banned?
    update_columns(attributes)
    release_restriction_holds!(announce: true) if ban_lifted
    return unless newly_banned && hackatime_restricted?

    close_cable_connections
    # Orders waiting on Hackatime move to the ban hold right after this, so the DM counts them as held.
    waiting = shop_orders.on_hold.where(hold_reason: ShopOrder::NO_HACKATIME, held_by_id: nil).count
    Notices.hackatime_banned(self, orders_held: hold_open_orders!(restriction_reason, announce: false) + waiting)
  end

  def override_hackatime_ban! = update_column(:hackatime_ban_overridden_at, Time.current)

  def clear_hackatime_ban_override!
    update_column(:hackatime_ban_overridden_at, nil)
    close_cable_connections if hackatime_restricted?
  end

  def role_label = role.humanize

  def display_name = username.present? ? "@#{username}" : (name.presence || "Someone")

  def postal_first_name = first_name.presence || name.to_s.split.first

  def postal_last_name = last_name.presence || name.to_s.split[1..]&.join(" ").presence

  # Hack Club Auth sends the account name only with the `profile` scope, so most members have just the address name.
  def submission_first_name = postal_first_name.presence || address_first_name.presence

  def submission_last_name = postal_last_name.presence || address_last_name.presence

  # HCA leaves out `addresses` when it has none or no scope to share them, so a missing key keeps what we had.
  def assign_hca_profile(identity)
    addresses = Array(identity&.dig("addresses")).grep(Hash)
    address = addresses.find { |a| a["primary"] } || addresses.first
    return if address.nil?

    self.address_first_name = address["first_name"].presence
    self.address_last_name = address["last_name"].presence
  end

  def shipping_name
    [ address_first_name, address_last_name ].compact_blank.join(" ").presence ||
      [ first_name, last_name ].compact_blank.join(" ").presence || name
  end

  def address_lines
    [ address_line_1, address_line_2, [ city, state, postal_code ].compact_blank.join(", "), country ]
      .compact_blank
  end

  def address_on_file? = address_line_1.present?

  # shop_region is only asked for when Hack Club Auth has no country, so the address always wins.
  def home_region
    return ShopItemRegion.region_for_country(country) if country.present?

    shop_region || ShopItemRegion.region_for_country(nil)
  end

  # Tutorial stickers can be ordered before Hack Club Auth has an address; they take the first one it sends.
  def fill_waiting_addresses!
    return unless address_on_file?

    shop_orders.on_hold.where(hold_reason: ShopOrder::NO_ADDRESS).find_each do |order|
      order.address_arrived!
    end
  end

  # Called after the trust level is recorded, so a banned account's order moves to the ban hold instead of out.
  def release_hackatime_holds!
    return unless hackatime_connected?

    shop_orders.on_hold.where(hold_reason: ShopOrder::NO_HACKATIME, held_by_id: nil).find_each(&:hackatime_linked!)
  end

  # One pinned Hackatime prompt from the tutorial stickers step (ordered or skipped) until a working token is saved.
  def sync_hackatime_notice!
    notice = notifications.hackatime.first
    return notice&.destroy if hackatime_connected? || !tutorial_reward_used?

    text = hackatime_notice_text
    if notice
      notice.update!(text) if notice.slice(:title, :path).symbolize_keys != text.slice(:title, :path)
    else
      Notification.record!(user: self, kind: :hackatime, **text)
    end
  end

  def hackatime_notice_text
    routes = Rails.application.routes.url_helpers
    project = projects.real.order(created_at: :desc).first
    path = project ? routes.edit_project_path(project) : routes.new_project_path
    if shop_orders.on_hold.exists?(hold_reason: ShopOrder::NO_HACKATIME)
      { title: "Your stickers are on hold", body: "Connect Hackatime on a new project to release your stickers.", path: path }
    else
      { title: "Connect Hackatime", body: "Start your first project and connect Hackatime to earn coins.", path: path }
    end
  end

  def onboarded? = onboarding_done?

  def walkable_onboarding_step
    Onboarding::STEPS.include?(onboarding_step) ? onboarding_step : Onboarding::FIRST_STEP
  end

  def portrait_url
    if avatar.attached?
      return avatar.url if avatar.service.public?

      return Rails.application.routes.url_helpers.rails_storage_proxy_path(avatar, only_path: true)
    end

    Onboarding.portrait_url(portrait.presence || Onboarding::PORTRAITS.first)
  end

  def advance_onboarding!
    return if onboarded?

    index = Onboarding::STEPS.index(walkable_onboarding_step)
    next_step = Onboarding::STEPS[index + 1] || "done"
    update_columns(onboarding_step: self.class.onboarding_steps[next_step],
                   onboarded_at: (Time.current if next_step == "done"))

    return unless onboarded?

    AssignUsernameJob.perform_later(user_id: id)
    Notices.welcome(self)
    Notification.record!(user: self, kind: :welcome, title: "Welcome to #{Keep::NAME}!",
                         body: "Do the two-minute tutorial and earn #{ShopItem::TUTORIAL_PRICE} coins for tutorial stickers!",
                         path: Notification.routes.overview_path)
    sync_identity_notice!
  end

  # A practice project for the tutorial is made once, by anyone who hasn't been through the walkthrough.
  def tutorial_project
    return @tutorial_project if defined?(@tutorial_project)

    @tutorial_project = projects.find_by(tutorial: true)
  end

  def needs_tutorial_project? = tour_seen_at.nil? && projects.none?

  TUTORIAL_DONE_NOTICE = "Tutorial done! Click your new island to join a campaign."

  def tutorial_finished? = projects.where(tutorial: true, status: :approved).exists?

  # A refunded or rejected sticker order still counts, so the stickers are bought at most once.
  def tutorial_reward_claimed?
    shop_orders.joins(:shop_item).where(shop_items: { tutorial_reward: true }).exists?
  end

  def tutorial_reward_declined? = tutorial_reward_declined_at.present?

  def tutorial_reward_available? = tutorial_finished? && !tutorial_reward_claimed? && !tutorial_reward_declined?

  # The tutorial payout is earmarked for the stickers: ordering them or skipping them spends it for good,
  # even if staff later refund or reject the order.
  def tutorial_reward_used? = tutorial_reward_declined? || tutorial_reward_claimed?

  # Locked like a shop order, so a skip and a sticker order sent together can't both take the coins.
  def decline_tutorial_reward!
    with_lock do
      return false unless tutorial_reward_available?

      update!(tutorial_reward_declined_at: Time.current)
    end
  end

  def coins = balances.coins

  def gems = balances.gems

  def xp = balances.xp

  def coins_awaiting_check = @coins_awaiting_check ||= projects.real.awaiting_release.sum(&:coins_awaiting_check)

  # Balances are held on the instance for the request; a grant or reversal through LedgerEntry drops them.
  def forget_balances
    @balances = nil
    @coins_awaiting_check = nil
  end

  def reload(...)
    @balances = nil
    @coins_awaiting_check = nil
    remove_instance_variable(:@tutorial_project) if defined?(@tutorial_project)
    super
  end

  def spent_coins
    shop_orders.counted.joins(:shop_item).where(shop_items: { tutorial_reward: false }).sum(:total_coins) +
      (tutorial_reward_used? ? ShopItem::TUTORIAL_PRICE : 0)
  end

  def spendable_coins
    available = coins - spent_coins
    available - held_coins(available)
  end

  def held_coins(available = coins - spent_coins)
    LedgerEntry.held_coins(extras: balances.extras, shipping: balances.shipping, available: available)
  end

  # A reversal after the coins were spent leaves the balance below zero; nothing more can be bought until it climbs back.
  def in_debt? = spendable_coins.negative?

  def debt_coins = in_debt? ? -spendable_coins : 0

  def spent_gems = shop_orders.counted.sum(:total_gems)

  def spendable_gems = gems - spent_gems

  def shells = shell_entries.sum(:amount)

  def level = Keep.level_for(xp)

  def time_zone_or_default = (time_zone if time_zone.present? && ActiveSupport::TimeZone[time_zone]) || "UTC"

  def today = Time.current.in_time_zone(time_zone_or_default).to_date

  def streak_kept_today? = activity_today&.qualified? || false

  def seconds_today = activity_today&.seconds.to_i

  def activity_today
    return @activity_today if defined?(@activity_today)

    @activity_today = activity_days.find_by(on: today)
  end

  def counted_seconds = HackatimeLink.where(project: projects).sum(:counted_seconds)

  def counted_hours = hours(counted_seconds)

  def circuit = circuit_memberships.active.first&.circuit

  def hackatime_connected?
    hackatime_access_token.present? && !hackatime_token_expired?
  end

  def hackatime_token_expired?
    hackatime_token_expires_at.present? && hackatime_token_expires_at <= Time.current
  end

  def counting_start_on
    hackatime_start_on || Setting.current.default_hackatime_start_on
  end

  def inherits_start_date? = hackatime_start_on.nil?

  # Mutes saved before a category became required are ignored rather than rewritten.
  def muted_notices = super.to_a.map(&:to_s) & Notice::OPTIONAL_KEYS

  def balances = @balances ||= LedgerEntry.balances_for(self)
  private :balances

  def keep_notices!(wanted)
    wanted = Array(wanted).map(&:to_s)
    update!(muted_notices: Notice::OPTIONAL_KEYS - wanted)
  end

  def muted_notification_kind?(kind)
    Notification::MUTABLE_KINDS.key?(kind.to_s) && muted_notification_kinds.include?(kind.to_s)
  end

  def keep_notification_kinds!(wanted)
    update!(muted_notification_kinds: Notification::MUTABLE_KINDS.keys - Array(wanted).map(&:to_s))
  end

  def hidden_from_leaderboards? = leaderboard_hidden? || super_admin?

  def show_on_leaderboards!(shown)
    update!(leaderboard_hidden: !shown)
    Leaderboard.expire
    TbhGame.expire_leaderboard
  end

  # Failing any check here is a 404, not a refusal, so this can't be used to enumerate accounts.
  def profile_visible? = username.present? && !hidden_from_public?

  def hidden_from_public? = suspended? || hackatime_restricted?

  RENAME_COOLDOWN = 3.days

  def rename_available_at
    username_changed_at && username_changed_at + RENAME_COOLDOWN
  end

  # Only the latest former name redirects, and only until someone else takes it.
  def rename!(to, cooldown: true)
    previous = username
    self.username = to
    renaming = username_changed?

    if renaming && cooldown && rename_available_at&.future?
      errors.add(:username, "can only be changed once every 3 days")
      return false
    end

    transaction do
      self.username_changed_at = Time.current if renaming && cooldown
      return false unless save(context: :rename)

      if renaming
        FormerUsername.where(user_id: id).or(FormerUsername.where(username: [ previous, username ])).delete_all
        FormerUsername.create!(user: self, username: previous) if previous.present?
      end
    end

    true
  end

  def share_card_renderer = ShareCard

  def share_card_filename = username

  def lapse_connected?
    lapse_access_token.present? && (lapse_token_expires_at.nil? || lapse_token_expires_at > Time.current)
  end

  def disconnect_lapse!
    update!(lapse_access_token: nil, lapse_token_expires_at: nil)
  end

  def custom_avatar? = avatar_parts.present?

  def unlocked?(kind, key) = unlocks.exists?(kind: kind, key: key)

  def unlocked_keys(kind) = unlocks.where(kind: kind).pluck(:key)

  # Composes the layers, stores the result as the avatar and keeps the parts so the maker reopens on them.
  def save_avatar!(parts)
    parts = Avatar.normalize(parts, unlocked: unlocked_keys(:avatar_part))
    png = Avatar.compose(parts)
    transaction do
      update!(avatar_parts: parts)
      avatar.attach(io: StringIO.new(png), filename: "#{id}-avatar.png", content_type: "image/png")
    end
  end

  # Back to the Slack photo: the parts go, and the next fetch is allowed to overwrite the attachment again.
  def remove_custom_avatar!
    update!(avatar_parts: {})
    avatar.purge_later
    FetchAvatarJob.perform_later(user_id: id) if avatar_url.present?
  end

  def slack_photo_connected? = slack_user_token.present?

  def disconnect_slack_photo! = update!(slack_user_token: nil)

  def disconnect_hackatime!
    update!(
      hackatime_access_token: nil,
      hackatime_refresh_token: nil,
      hackatime_token_expires_at: nil
    )
  end

  private

  # The cable connection checks the account only when it opens. Sent after commit so the
  # reconnect check can't read the account from before the change.
  def close_cable_connections
    ActiveRecord.after_all_transactions_commit do
      ActionCable.server.remote_connections.where(current_user: self).disconnect(reconnect: false)
    end
  end

  def profile_frame_is_unlocked
    return if profile_frame.nil? || !profile_frame_changed? || unlocked?(:profile_frame, profile_frame)

    errors.add(:profile_frame, "isn't yours yet")
  end

  def record_admin_edit
    actor = Current.actor
    return if actor.blank? || (actor == self && !actor.admin?)

    changes = AdminAction.diff(self, AdminAction::USER_FIELDS)
    return if changes.empty?

    AdminAction.record(actor: actor, target: self, action: "user.updated", changes: changes)
  end

  def username_is_not_spoken_for
    return if username.blank? || !username_changed?

    if Usernames.reserved?(username)
      errors.add(:username, "is reserved")
    elsif Usernames.profane?(username)
      errors.add(:username, "is not allowed")
    end
  end
end
