# frozen_string_literal: true

module Review
  class ReviewNotesController < BaseController
    before_action :set_note

    def edit
    end

    def update
      if @note.edit_note!(by: current_user, body: params.expect(review_note: [ :body ])[:body])
        redirect_to review_project_path(@project, anchor: @note.anchor), notice: "Review note updated."
      else
        render :edit, status: :unprocessable_content
      end
    end

    private

    def set_note
      @project = review_project
      @note = @project.events.find(params[:id])
      raise ActionController::RoutingError, "Not Found" unless @note.note_editable_by?(current_user)
    end
  end
end
