# frozen_string_literal: true

class ShipNotesController < ApplicationController
  throttle to: 20, within: 1.minute, only: :update, by: -> { current_user.id }, with: -> { throttled_form }

  def update
    project = current_user.projects.find(params[:project_id])
    return redirect_to project, alert: settings.default_locked_message if submissions_locked?

    problem = project.edit_ship_note(params.expect(ship_note: [ :body ])[:body])
    return redirect_to project, alert: problem if problem

    redirect_to project_path(project, anchor: project.latest_ship_event.anchor), notice: "Note saved!"
  end
end
