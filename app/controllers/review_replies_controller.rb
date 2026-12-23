# frozen_string_literal: true

class ReviewRepliesController < ApplicationController
  throttle to: 10, within: 1.minute, only: :create, name: "minute", by: -> { current_user.id }, with: -> { head :too_many_requests }
  throttle to: 60, within: 1.hour, only: :create, name: "hour", by: -> { current_user.id }, with: -> { head :too_many_requests }

  def create
    project = Project.not_draft.find(params[:project_id])
    review = project.events.shared.where(kind: %i[approved rejected]).find(params[:review_event_id])
    raise ActionController::RoutingError, "Not Found" unless review.replyable_by?(current_user)

    reply = project.events.new(actor: current_user, kind: :commented, visibility: :shared,
                               body: params[:body].to_s.strip, details: { "review_event_id" => review.id })
    if reply.save
      notify_recipient(project, review, reply)
      redirect_to destination(project, review), notice: "Reply added."
    else
      redirect_to destination(project, review), alert: reply.errors.full_messages.to_sentence
    end
  end

  private

  def destination(project, review)
    if current_user.id == project.user_id
      project_path(project, anchor: review.anchor)
    else
      review_project_path(project, anchor: review.anchor)
    end
  end

  def notify_recipient(project, review, reply)
    to_reviewer = current_user.id == project.user_id
    recipient = to_reviewer ? review.actor : project.user
    return if recipient.nil? || recipient == current_user || recipient.suspended?
    return if to_reviewer && !recipient.can_review?

    path = to_reviewer ? review_project_path(project, anchor: review.anchor) : project_path(project, anchor: review.anchor)
    Notification.record!(user: recipient, actor: current_user, kind: :message, subject: project,
                         title: "#{current_user.display_name} replied on #{project.title}",
                         body: reply.body.truncate(140), path: path)
    Notice.deliver(user: recipient, category: to_reviewer ? :reviewer : :verdict, template: :review_reply,
                   path: path, project: project, message: reply.body)
  end
end
