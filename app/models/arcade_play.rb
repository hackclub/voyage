# frozen_string_literal: true

# A Fairgrounds run while it's played. The server makes every random draw and keeps the moves, so the
# browser never holds more than the draws already used. `steps` lists, for the opening and each step,
# how many moves and draws the run had after it, and for Crate Hold the tick the pieces fell to.
class ArcadePlay < ApplicationRecord
  TTL = 2.hours
  KEPT_FOR = 3.days
  MAX_MOVES = 10_000
  # Allowed on top of the time played, for the first moves of a run and the browser's clock running ahead.
  SLACK_MS = 2_000

  Refused = Class.new(StandardError)
  Conflict = Class.new(StandardError)
  Finished = Data.define(:score, :won, :outcome, :cleared, :moves, :duration_ms, :shells)

  belongs_to :user

  # A run is paid when silver shells are on for the player and they're under the game's daily cap as it starts.
  def self.begin!(user, game, variant, shells:)
    user.arcade_plays.where(created_at: ...KEPT_FOR.ago).delete_all
    recorder = Arcade::Draws.new
    Arcade::GAMES.fetch(game)[:engine].opening(recorder, variant)
    create!(user: user, run_id: SecureRandom.uuid, game: game, variant: variant, day: user.today, draws: recorder.values,
            paid: shells && ShellEntry.earned_today(user, game) < ShellEntry::DAILY_CAP,
            steps: [ { "moves" => 0, "draws" => recorder.values.size, "tick" => nil } ])
  end

  # What the browser needs to rebuild the run: Harbor Lights gets its board, the other games every draw
  # made so far with the moves that used them.
  def record
    if spec[:steps]
      { draws: draws, moves: moves, tick: steps.last["tick"], step: steps.size - 1 }
    else
      board = engine.opening(Arcade::Draws.new(draws), variant)
      { board: { lit: board.lit, par: board.par, dark_par: board.dark_par } }
    end
  end

  # Plays the step's moves, then for Crate Hold lets the pieces fall until `tick`, and returns the draws
  # that made. A step sent again after its reply was lost returns the same draws.
  def step!(index, new_moves, tick)
    raise Refused unless spec[:steps] && new_moves.is_a?(Array) && index.is_a?(Integer)

    with_lock do
      raise Refused if finished_at || expired?
      return replayed_step(index, new_moves, tick) if index.between?(1, steps.size - 1)
      raise Conflict unless index == steps.size

      all = moves + new_moves
      raise Refused if all.size > MAX_MOVES || all.size * spec[:min_move_ms] > elapsed_ms + SLACK_MS
      raise Refused unless tick.nil? == spec[:tick_ms].nil?
      raise Refused if tick && tick * spec[:tick_ms] > elapsed_ms + SLACK_MS

      recorder = Arcade::Draws.new(draws)
      game = replay(recorder, moves) or raise Refused
      engine.play(game, new_moves, tick: tick) or raise Refused
      made = recorder.values.drop(draws.size)
      update!(moves: all, draws: recorder.values,
              steps: steps + [ { "moves" => all.size, "draws" => recorder.values.size, "tick" => tick } ])
      made
    end
  end

  # For step games the moves must be the ones already sent. Refused unless the replayed game is over.
  def finish!(submitted)
    with_lock do
      raise Conflict if finished_at
      raise Refused if expired? || !submitted.is_a?(Array) || submitted.size > MAX_MOVES
      raise Refused if spec[:steps] && submitted != moves
      # A game without steps is timed by the server at both ends, so it gets no slack.
      raise Refused if submitted.size * spec[:min_move_ms] > elapsed_ms + (spec[:steps] ? SLACK_MS : 0)

      recorder = Arcade::Draws.new(draws)
      game = replay(recorder, submitted) or raise Refused
      score, won, outcome, cleared = engine.finish(game, submitted)
      raise Refused if score.nil?

      update!(moves: submitted, draws: recorder.values, finished_at: Time.current)
      Finished.new(score: score, won: won, outcome: outcome, cleared: cleared, moves: submitted.size,
                   duration_ms: elapsed_ms, shells: paid ? spec[:shells].call(score, game, variant) : nil)
    end
  end

  private

  def spec = Arcade::GAMES.fetch(game)

  def engine = spec[:engine]

  def expired? = created_at < TTL.ago

  def elapsed_ms = ((Time.current - created_at) * 1000).round

  def replay(recorder, played)
    engine.play(engine.opening(recorder, variant), played, tick: steps.last["tick"])
  end

  def replayed_step(index, new_moves, tick)
    before, after = steps[index - 1], steps[index]
    raise Conflict unless new_moves == moves[before["moves"]...after["moves"]] && tick == after["tick"]

    draws[before["draws"]...after["draws"]]
  end
end
