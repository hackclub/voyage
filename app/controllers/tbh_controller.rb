# frozen_string_literal: true

# Every request first pays what the clock owes and claims the clicks the page is holding, so a
# purchase can spend tbhs clicked a moment ago without a separate sync.
class TbhController < ApplicationController
  throttle to: 120, within: 1.minute, by: -> { current_user.id }, with: -> { head :too_many_requests }

  around_action :settle

  def sync
    render json: payload
  end

  def buy
    bought = if (producer = Tbh.producer(params[:producer].to_s))
      @game.buy_producer!(producer, purchase_amount(producer))
    elsif (upgrade = Tbh.upgrade(params[:upgrade].to_s))
      @game.buy_upgrade!(upgrade)
    end
    render json: payload, status: bought ? :ok : :unprocessable_content
  end

  def prestige
    status = @game.prestige! ? :ok : :unprocessable_content
    render json: payload, status: status
  end

  private

  def purchase_amount(producer)
    case params[:amount].to_s
    when "max" then @game.max_affordable(producer)
    when "10" then 10
    else 1
    end
  end

  # Locked for the whole request so two tabs can't both collect the same idle time or spend the same bank.
  def settle
    @game = current_user.tbh_game || TbhGame.create_or_find_by!(user: current_user)
    @game.with_lock do
      @away = @game.sync!(params[:clicks])
      yield
    end
  end

  def payload
    data = { state: @game.as_state, away: @away.to_h }
    data[:leaderboard] = leaderboard if params[:leaderboard]
    data
  end

  def leaderboard
    rows = TbhGame.leaderboard.map do |row|
      row.except(:user_id, :username).merge(url: profile_path(row[:username]), me: row[:user_id] == current_user.id)
    end
    { rows: rows, rank: @game.rank, hidden: current_user.hidden_from_leaderboards? }
  end
end
