# frozen_string_literal: true

class NameRefreshesController < ApplicationController
  throttle to: 5, within: 1.minute, by: -> { current_user.id },
           with: -> { render json: { status: "retry" }, status: :too_many_requests }

  def create
    render json: { status: current_user.refresh_profile_name! }
  end
end
