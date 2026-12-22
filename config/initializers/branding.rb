# frozen_string_literal: true

module Keep
  NAME = "Voyage"
  TAGLINE = "Explore Treasure Island and find prizes!"
  CONTACT_EMAIL = "voyage@hackclub.com"
  FRAUD_URL = "https://fraud.hackclub.com/"

  LOGO_URL = "/logo.webp"
  SMALL_LOGO_URL = "/logo-480.webp"
  ICON_URL = "/icon.png"

  OG_IMAGE_URL = "/og.jpg"
  OG_WIDTH = 1200
  OG_HEIGHT = 630

  # XP needed to reach each level, index 0 = level 1. Roughly ×1.7 per step;
  # the top is about 100 hours at ShopItem::COINS_PER_HOUR, since each coin earned is also 1 XP.
  LEVEL_THRESHOLDS = [ 0, 10, 17, 28, 48, 80, 135, 230, 385, 650 ].freeze
  MAX_LEVEL = LEVEL_THRESHOLDS.size

  def self.level_for(xp)
    LEVEL_THRESHOLDS.rindex { |threshold| xp >= threshold }.to_i + 1
  end

  # nil = at the top level ("nothing further to earn"), distinct from 0 = "0 to go".
  def self.next_level_for(xp)
    index = LEVEL_THRESHOLDS.index { |threshold| xp < threshold }
    index && [ LEVEL_THRESHOLDS[index], index + 1 ]
  end

  Rung = Data.define(:xp) do
    def level = Keep.level_for(xp)

    def next_level = Keep.next_level_for(xp)

    def floor = LEVEL_THRESHOLDS[level - 1]

    def span = next_level ? next_level.first - floor : 1

    def progress = next_level ? xp - floor : 1

    def to_go = next_level ? next_level.first - xp : 0
  end

  def self.rung_for(xp) = Rung.new(xp: xp)
end
