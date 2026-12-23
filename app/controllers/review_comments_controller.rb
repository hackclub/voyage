# frozen_string_literal: true

class ReviewCommentsController < ApplicationController
  throttle to: 10, within: 1.minute, only: :create, name: "minute", by: -> { current_user.id }, with: -> { throttled_form }
  throttle to: 60, within: 1.hour, only: :create, name: "hour", by: -> { current_user.id }, with: -> { throttled_form }

  before_action :set_decision

  def create
    comment = @decision.review_comments.new(author: current_user, body: params[:body].to_s)
    return reject_form(comment.errors.full_messages.to_sentence, decision_page) unless comment.save

    Notices.review_comment(comment)
    replace_thread(helpers.dom_id(comment))
  end

  def destroy
    comment = @decision.review_comments.find(params[:id])
    raise ActionController::RoutingError, "Not Found" unless comment.removable_by?(current_user)

    comment.destroy!
    replace_thread
  end

  def dismiss
    raise ActionController::RoutingError, "Not Found" if !can_review? || owner?

    @decision.review_comments.find(params[:id]).update!(dismissed_at: Time.current)
    replace_thread
  end

  private

  # 404 rather than 403: whether a project was reviewed isn't public.
  def set_decision
    @decision = ProjectEvent.find(params[:review_decision_id])
    raise ActionController::RoutingError, "Not Found" unless @decision.discussable_by?(current_user)
  end

  def owner? = @decision.project.user_id == current_user.id

  def decision_page(anchor = @decision.anchor)
    owner? ? project_path(@decision.project, anchor: anchor) : review_project_path(@decision.project, anchor: anchor)
  end

  def replace_thread(anchor = @decision.anchor)
    respond_to do |format|
      format.turbo_stream do
        thread = ReviewThreadComponent.new(decision: @decision, viewer: current_user, updated: true)
        render turbo_stream: turbo_stream.replace(helpers.dom_id(@decision, :thread), thread)
      end
      format.html { redirect_to decision_page(anchor) }
    end
  end
end
