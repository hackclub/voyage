# frozen_string_literal: true

module Review
  class ActivitiesController < BaseController
    def show
      project = Project.not_draft.includes(:user).find(params[:project_id])
      snapshot = project.current_ship_snapshot
      @activity = ShipActivity.new(snapshot) if snapshot
      render layout: false
    end
  end
end
