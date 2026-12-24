# frozen_string_literal: true

class DevlogDraftPreviewsController < ApplicationController
  include DevlogPreviewing

  def show
    @project = current_user.projects.find(params[:project_id])
    @draft = @project.devlog_draft
    if @draft
      # Never saved or validated: Devlog's create callbacks lock the project and stamp its hours.
      @devlog = Devlog.new(body: @draft.body, link: previewable_link(@draft.link), created_at: Time.current,
                           covered_seconds: Devlog.payout(@project).covered_seconds)
      @mentioned = mentioned_in(@devlog.body)
      @media = @draft.media.attachments.select(&:persisted?) + chosen_timelapses(@draft.lapse_ids)
    end
    render layout: false
  end
end
