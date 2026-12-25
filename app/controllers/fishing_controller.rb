# frozen_string_literal: true

# The server picks the fish, its starting weight, the bite delay and the seed for the fish's movement
# when the line goes out, and seals them into the cast token. The browser reports only the ticks where
# the button changed state, and FishingReel replays the reel-in to decide whether and how it was caught.
class FishingController < ApplicationController
  include SignedRunToken
  signed_run_token_salt "fishing"

  # Stardew's 600–30000 ms wait at fishing level 0, halved by bait.
  BITE_MS = 300..15_000
  CAST_TTL = 3.minutes
  MAX_TICKS = CAST_TTL.to_i * 60
  # Covers clock jitter between the browser's frames and the server's timestamps.
  SLACK_MS = 250
  # A tab opened before the fish speed rule changed plays the old rule (100) until it reloads.
  SPEED_RULES = [ FishingReel::SPEED_DIFFICULTY_MAX, 100.0 ].freeze

  throttle to: 30, within: 1.minute, only: :cast, by: -> { current_user.id }, with: -> { head :too_many_requests }
  throttle to: 30, within: 1.minute, only: :reel, name: "fishing-reel", by: -> { current_user.id },
           with: -> { head :too_many_requests }

  def cast
    rod, bait = FishingGear.equipped(current_user, catch_counts)
    fish = Fish.roll(zone: rod.zone, tier_weights: bait.tier_weights)
    difficulty = (fish.difficulty + rod.difficulty).clamp(0, 100)
    bite_ms = (rand(BITE_MS) * rod.bite * bait.bite).round.clamp(BITE_MS)
    seed = FishingReel.new_seed
    token = issue(
      { "id" => SecureRandom.uuid, "user_id" => current_user.id, "species" => fish.key,
        "grams" => fish.roll_grams(params[:power], bias: rod.bias), "bite_ms" => bite_ms, "seed" => seed,
        "difficulty" => difficulty, "cast_at" => Time.current.to_f },
      expires_in: CAST_TTL, purpose: :cast
    )
    render json: { token: token, bite_ms: bite_ms, seed: seed, difficulty: difficulty, motion: fish.motion,
                   color: fish.color }
  end

  def gear
    counts = catch_counts
    rod, bait = FishingGear.equipped(current_user, counts)
    rod = FishingGear.rod(params[:rod].to_s) if params.key?(:rod)
    bait = FishingGear.bait(params[:bait].to_s) if params.key?(:bait)
    return head :unprocessable_content unless rod&.unlocked?(counts) && bait&.unlocked?(counts)

    current_user.update_columns(fishing_rod: rod.key, fishing_bait: bait.key, updated_at: Time.current)
    render json: { rod: rod.key, bait: bait.key }
  end

  def reel
    cast = read(params[:token], purpose: :cast)
    return head :unprocessable_content if cast.nil? || cast["user_id"] != current_user.id || !cast["seed"]

    toggles = params[:toggles] || []
    return head :unprocessable_content unless valid_toggles?(toggles)

    elapsed_ms = (Time.current.to_f - cast["cast_at"]) * 1000
    max_ticks = [ ((elapsed_ms - cast["bite_ms"] + SLACK_MS) / FishingReel::TICK_MS).floor, MAX_TICKS ].min
    return head :unprocessable_content unless max_ticks.positive?

    fish = Fish.find(cast["species"])
    result = SPEED_RULES.lazy.map do |speed_difficulty_max|
      FishingReel.new(difficulty: cast.fetch("difficulty", fish.difficulty), motion: fish.motion, seed: cast["seed"],
                      speed_difficulty_max:).play(toggles, max_ticks: max_ticks)
    end.find { |replay| replay.outcome == :caught }
    return head :unprocessable_content unless result

    record = current_user.fish_catches.where(species: fish.key).maximum(:weight_grams)
    before = catch_counts
    fish_catch = current_user.fish_catches.create!(
      species: fish.key, weight_grams: fish.shrink(cast["grams"], steps: result.shrinks, perfect: result.perfect),
      perfect: result.perfect, cast_id: cast["id"]
    )
    after = before.merge(fish.key => before.fetch(fish.key, 0) + 1)
    unlocked = (FishingGear::RODS + FishingGear::BAITS).select { |item| item.unlocked?(after) && !item.unlocked?(before) }
    render json: { species: fish.name, key: fish.key, grams: fish_catch.weight_grams, color: fish.color,
                   sprite: fish.sprite, zone: fish.zone,
                   perfect: fish_catch.perfect, record: record.nil? || fish_catch.weight_grams > record,
                   campaign_progress: CampaignStepAction.exists?(subject: fish_catch),
                   count: after[fish.key], unlocked: unlocked.map { |item| { kind: item.is_a?(FishingGear::Rod) ? "rod" : "bait", key: item.key, name: item.name } } }
  rescue ActiveRecord::RecordNotUnique
    head :conflict
  end

  private

  def catch_counts = FishCatch.counts_for(current_user)

  def valid_toggles?(toggles)
    toggles.is_a?(Array) && toggles.all? { |tick| tick.is_a?(Integer) && tick.between?(0, MAX_TICKS) } &&
      toggles.each_cons(2).all? { |a, b| a < b }
  end
end
