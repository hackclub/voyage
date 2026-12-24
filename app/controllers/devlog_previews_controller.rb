# frozen_string_literal: true

class DevlogPreviewsController < ApplicationController
  include DevlogPreviewing

  def create
    @project = current_user.projects.find(params[:project_id])
    @devlog = @project.devlogs.find(params[:devlog_id])
    typed = params.require(:devlog).permit(:body, :link, lapse_ids: [])
    @devlog.assign_attributes(body: typed[:body].to_s.first(Devlog::BODY_MAX), link: previewable_link(typed[:link]))
    @mentioned = mentioned_in(@devlog.body)
    # New files replace the saved ones, and the browser shows those itself.
    @media = params[:replaces_media].present? ? [] : @devlog.viewable_media
    @media += timelapses(typed[:lapse_ids])
    render layout: false
  end

  private

  # No `lapse_ids` key means the picker never loaded, so the current timelapses stay.
  def timelapses(ids)
    return @devlog.viewable_timelapses if ids.nil?

    chosen_timelapses(ids.compact_blank.uniq, devlog: @devlog)
  end
end
