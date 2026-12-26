# frozen_string_literal: true

class LikesController < ApplicationController
  include Likeables

  throttle to: 30, within: 1.minute, only: :create, name: "minute", by: -> { current_user.id }, with: -> { throttled_form }
  throttle to: 300, within: 1.hour, only: :create, name: "hour", by: -> { current_user.id }, with: -> { throttled_form }

  before_action :set_likeable

  def create
    kind = params.fetch(:kind, "like")
    raise ActionController::RoutingError, "Not Found" unless Like.kinds.key?(kind)

    Like.react!(current_user, @likeable, kind)
    replace_or_back
  rescue ActiveRecord::RecordInvalid => e
    back_to_likeable alert: e.record.errors.full_messages.to_sentence
  end

  def destroy
    current_user.likes.where(likeable: @likeable).destroy_all
    replace_or_back
  end

  private

  # A redirect would reload the feed from its first page and drop everything scrolled in below it.
  def replace_or_back
    respond_to do |format|
      format.turbo_stream do
        reactions = Reactions.for(@likeable, viewer: current_user)[@likeable]
        render turbo_stream: turbo_stream.replace(
          helpers.dom_id(@likeable, :like),
          ReactionsComponent.new(record: @likeable, viewer: current_user, reactions: reactions)
        )
      end
      format.html { back_to_likeable }
    end
  end

  def back_to_likeable(**options)
    back = url_from(request.referer)
    redirect_to back ? "#{back.split('#').first}##{helpers.dom_id(@likeable)}" : @likeable.mention_path, **options
  end
end
