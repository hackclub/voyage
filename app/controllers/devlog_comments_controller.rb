# frozen_string_literal: true

class DevlogCommentsController < ApplicationController
  include PublicDevlogs

  throttle to: 10, within: 1.minute, only: :create, name: "minute", by: -> { current_user.id }, with: -> { throttled_form }
  throttle to: 60, within: 1.hour, only: :create, name: "hour", by: -> { current_user.id }, with: -> { throttled_form }

  before_action :set_devlog

  def create
    comment = @devlog.devlog_comments.new(author: current_user, body: params[:body])

    unless comment.save
      return reject_form(comment.errors.full_messages.to_sentence, url_from(request.referer) || devlog_page)
    end

    notify_owner(comment)
    notify_earlier_commenters(comment)
    replace_thread_or_back helpers.dom_id(comment)
  end

  def destroy
    comment = @devlog.devlog_comments.find(params[:id])
    # 404 rather than 403: whether a note exists isn't worth confirming to somebody removing it without cause.
    raise ActionController::RoutingError, "Not Found" unless comment.removable_by?(current_user)

    comment.removed_by = current_user
    comment.destroy!
    replace_thread_or_back
  end

  private

  # A mentioned owner already hears about it through Mentions.
  def notify_owner(comment)
    return if Mentions.users_in(comment.body).exists?(id: @devlog.user_id)

    Notification.comment!(
      user: @devlog.user, actor: current_user, on: @devlog, subject: comment,
      title: "#{current_user.display_name} commented on your devlog for #{@devlog.project.title}",
      body: comment.body.truncate(140),
      path: devlog_page(helpers.dom_id(comment))
    )
  end

  # The owner already got a notification above, and anyone @-mentioned gets one from Mentions.
  def notify_earlier_commenters(comment)
    skipped = [ current_user.id, @devlog.user_id, *Mentions.users_in(comment.body).ids ]
    earlier = User.in_good_standing.where.not(id: skipped)
                  .where(id: @devlog.devlog_comments.where.not(id: comment.id).select(:author_id))

    earlier.find_each do |user|
      Notification.comment!(
        user: user, actor: current_user, on: @devlog, subject: comment,
        title: "#{current_user.display_name} also commented on a devlog for #{@devlog.project.title}",
        body: comment.body.truncate(140), path: devlog_page(helpers.dom_id(comment))
      )
    end
  end
end
