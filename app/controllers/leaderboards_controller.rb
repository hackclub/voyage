# frozen_string_literal: true

class LeaderboardsController < ApplicationController
  throttle_reads

  def show
    return redirect_to overview_path(book: "leaderboards") unless turbo_frame_request?

    @leaderboard = Leaderboard.new(current_user)
  end
end
