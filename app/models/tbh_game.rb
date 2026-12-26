# frozen_string_literal: true

# One clicker save per user. The server is the clock: passive income is paid for the time since the
# last sync from its own rate, and a sync can only claim as many clicks as a person could have made.
class TbhGame < ApplicationRecord
  belongs_to :user

  OFFLINE_CAP = 8.hours
  # Visible pages send a heartbeat every minute (heartbeat_controller.js), which syncs the game; a
  # longer gap means nobody had the site open.
  PRESENT_GAP = 150.seconds
  AWAY_SHARE = 0.10
  CLICK_WINDOW = 30.seconds
  CLICKS_PER_SECOND = 20
  CLICK_SLACK = 5
  # Level n needs n**4 million lifetime tbhs.
  PRESTIGE_UNIT = 1_000_000
  PRESTIGE_BONUS = 0.10
  BOARD_SIZE = 10
  BOARD_TTL = 30.seconds
  BOARD_CACHE_KEY = "tbh/leaderboard"

  scope :ranked, -> { where("lifetime > 0").order(lifetime: :desc, id: :asc) }

  # One shared board for everyone, so thousands of open islets cost one query per TTL.
  def self.leaderboard
    Rails.cache.fetch(BOARD_CACHE_KEY, expires_in: BOARD_TTL) do
      ranked.joins(:user).merge(User.on_leaderboards).includes(:user).limit(BOARD_SIZE).each_with_index.map do |game, i|
        { rank: i + 1, user_id: game.user_id, name: game.user.display_name, username: game.user.username,
          portrait: game.user.portrait_url, lifetime: game.lifetime, prestige: game.prestige }
      end
    end
  end

  def self.expire_leaderboard = Rails.cache.delete(BOARD_CACHE_KEY)

  def rank
    return unless lifetime.positive?

    self.class.where("lifetime > ?", lifetime).joins(:user).merge(User.on_leaderboards).count + 1
  end

  def owned(key) = producers.fetch(key, 0)

  def bought?(upgrade) = upgrades.include?(upgrade.key)

  # The first eight always show; past them, the shop shows the next two after the furthest one owned.
  def shown?(producer)
    furthest = Tbh::PRODUCERS.rindex { |p| owned(p.key).positive? } || -1
    Tbh::PRODUCERS.index(producer) < [ furthest + 3, 8 ].max
  end

  def multiplier = 1 + prestige * PRESTIGE_BONUS

  def unit_rate(producer)
    tiers = Tbh::PRODUCER_UPGRADES.count { |upgrade| upgrade.producer == producer.key && bought?(upgrade) }
    producer.rate * 2**tiers * multiplier
  end

  def producer_rate(producer) = owned(producer.key) * unit_rate(producer)

  def rate = Tbh::PRODUCERS.sum { |producer| producer_rate(producer) }

  def click_power
    doublings = Tbh::CLICK_UPGRADES.count { |upgrade| upgrade.effect == "double_click" && bought?(upgrade) }
    shares = Tbh::CLICK_UPGRADES.count { |upgrade| upgrade.effect == "rate_click" && bought?(upgrade) }
    multiplier * 2**doublings + rate * 0.01 * shares
  end

  def cost(producer, amount = 1)
    owned = owned(producer.key)
    (0...amount).sum { |i| (producer.cost * Tbh::COST_GROWTH**(owned + i)).ceil }
  end

  def max_affordable(producer)
    first = producer.cost * Tbh::COST_GROWTH**owned(producer.key)
    return 0 if bank < first

    count = Math.log(bank * (Tbh::COST_GROWTH - 1) / first + 1, Tbh::COST_GROWTH).floor
    count -= 1 while count.positive? && cost(producer, count) > bank
    count
  end

  def available?(upgrade)
    return false if bought?(upgrade)
    upgrade.producer ? owned(upgrade.producer) >= upgrade.owned : manual_clicks >= upgrade.clicks
  end

  def upgrade_hint
    locked = Tbh::UPGRADES.reject { |upgrade| bought?(upgrade) || available?(upgrade) }
    building = locked.select(&:producer).min_by { |upgrade| upgrade.owned - owned(upgrade.producer) }
    clicking = locked.select(&:clicks).min_by(&:clicks)
    producer = building && Tbh.producer(building.producer).name.pluralize(building.owned)

    if building && clicking
      "Own #{building.owned} #{producer} or click the tbh #{clicking.clicks} times in total to unlock an upgrade."
    elsif building
      "Own #{building.owned} #{producer} to unlock the next upgrade."
    elsif clicking
      "Click the tbh #{clicking.clicks} times in total to unlock the next upgrade."
    else
      "You've bought every upgrade."
    end
  end

  def self.prestige_level(lifetime) = Integer.sqrt(Integer.sqrt((lifetime / PRESTIGE_UNIT).floor))

  def prestige_gain = [ self.class.prestige_level(lifetime) - prestige, 0 ].max

  def tbhs_to_next_prestige = [ ((prestige + prestige_gain + 1)**4 * PRESTIGE_UNIT) - lifetime, 0 ].max

  Settlement = Data.define(:seconds, :passive)

  # Pays the passive income since the last sync and the clicks made meanwhile, and returns what
  # the passive income came to so the page can say what came in while the person was away.
  # The heartbeat passes claim: false so its sync doesn't shorten the next click sync's allowance.
  def sync!(clicks, now: Time.current, claim: true)
    elapsed = synced_at ? (now - synced_at).clamp(0, OFFLINE_CAP) : 0
    passive = rate * elapsed * (elapsed > PRESENT_GAP ? AWAY_SHARE : 1)
    earn(passive)
    clicks = claim ? clicks.to_i.clamp(0, claimable_clicks(now)) : 0
    self.manual_clicks += clicks
    earn(click_power * clicks)
    self.clicks_claimed_at = now if claim
    self.synced_at = now
    save! if clicks.positive? || passive.positive? || synced_at_was.nil?
    Settlement.new(seconds: elapsed.to_i, passive: passive)
  end

  def buy_producer!(producer, amount)
    price = cost(producer, amount)
    return false if amount < 1 || price > bank

    self.bank -= price
    producers[producer.key] = owned(producer.key) + amount
    save!
  end

  def buy_upgrade!(upgrade)
    return false unless available?(upgrade) && upgrade.cost <= bank

    self.bank -= upgrade.cost
    self.upgrades += [ upgrade.key ]
    save!
  end

  def prestige!
    gain = prestige_gain
    return false if gain.zero?

    update!(prestige: prestige + gain, bank: 0, producers: {}, upgrades: [])
  end

  def as_state
    {
      bank: bank, lifetime: lifetime, rate: rate, click_power: click_power, manual_clicks: manual_clicks,
      prestige: prestige, prestige_gain: prestige_gain, to_next_prestige: tbhs_to_next_prestige, upgrade_hint: upgrade_hint, bonus: (prestige * PRESTIGE_BONUS * 100).round,
      cost_growth: Tbh::COST_GROWTH,
      producers: Tbh::PRODUCERS.to_h { |p| [ p.key, { owned: owned(p.key), cost: cost(p), cost_10: cost(p, 10), gain: unit_rate(p), shown: shown?(p) } ] },
      upgrades: Tbh::UPGRADES.to_h { |u| [ u.key, bought?(u) ? "bought" : (available?(u) ? "available" : "locked") ] }
    }
  end

  private

  def claimable_clicks(now)
    claimed_at = clicks_claimed_at || synced_at
    window = claimed_at ? (now - claimed_at).clamp(0, CLICK_WINDOW) : 0
    (window * CLICKS_PER_SECOND).ceil + CLICK_SLACK
  end

  def earn(amount)
    self.bank += amount
    self.lifetime += amount
  end
end
