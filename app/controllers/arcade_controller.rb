# frozen_string_literal: true

# Fairgrounds runs. The server makes every random draw (ArcadePlay) and hands the browser only the ones
# a run has used, step by step, then replays the whole run before it's saved.
class ArcadeController < ApplicationController
  before_action { head :not_found unless fairgrounds? }
  before_action :set_play, only: %i[show step finish]
  throttle to: 30, within: 1.minute, only: :start, by: -> { current_user.id }, with: -> { head :too_many_requests }
  throttle to: 300, within: 1.minute, only: :step, name: "arcade-step", by: -> { current_user.id },
           with: -> { head :too_many_requests }
  throttle to: 30, within: 1.minute, only: :finish, name: "arcade-finish", by: -> { current_user.id },
           with: -> { head :too_many_requests }

  def start
    game = params[:game].to_s
    variant = params[:variant].presence&.to_s
    return head :unprocessable_content unless Arcade.game(game) && Arcade.variant?(game, variant)

    play = ArcadePlay.begin!(current_user, game, variant, shells: silver_shells?)
    body = { run_id: play.run_id, **play.record }
    body[:paid] = play.paid if silver_shells?
    render json: body
  end

  def show
    render json: { run_id: @play.run_id, **@play.record }
  end

  def step
    render json: { draws: @play.step!(params[:index], params[:moves], params[:tick]) }
  rescue ArcadePlay::Conflict
    head :conflict
  rescue ArcadePlay::Refused
    head :unprocessable_content
  end

  def finish
    saved, shells = ArcadeRun.transaction do
      finished = @play.finish!(params[:moves])
      saved = current_user.arcade_runs.create!(
        run_id: @play.run_id, game: @play.game, variant: @play.variant, score: finished.score,
        moves: finished.moves, won: finished.won, outcome: finished.outcome, cleared: finished.cleared,
        duration_ms: finished.duration_ms
      )
      [ saved, finished.shells && silver_shells? ? ShellEntry.reward!(saved, finished.shells) : nil ]
    end
    best = ArcadeRun.records_for(current_user).find { |record| record.game == saved.game && record.variant == saved.variant }
    body = { score: saved.score, won: saved.won, record: best&.id == saved.id,
             best: best && { score: best.score, moves: best.moves, won: best.won } }
    body[:outcome] = saved.outcome if saved.outcome
    body[:campaign_progress] = true if CampaignStepAction.exists?(subject: saved)
    if shells
      earned = ShellEntry.earned_this_week(current_user)
      body.merge!(shells: shells, shell_balance: current_user.shells, shells_earned_this_week: earned,
                  shells_left_this_week: ShellEntry::WEEKLY_CAP - earned)
    end
    render json: body
  rescue ArcadePlay::Conflict, ActiveRecord::RecordNotUnique
    head :conflict
  rescue ArcadePlay::Refused
    head :unprocessable_content
  end

  private

  def set_play
    @play = current_user.arcade_plays.find_by(run_id: params[:run_id].to_s)
    head :not_found unless @play
  end
end
