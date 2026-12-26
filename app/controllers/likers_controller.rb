# frozen_string_literal: true

class LikersController < ApplicationController
  include Likeables

  before_action :set_likeable

  def index
    @kind = params[:kind]
    raise ActionController::RoutingError, "Not Found" unless @likeable.mention_author == current_user
    raise ActionController::RoutingError, "Not Found" unless @kind.nil? || Like.kinds.key?(@kind)

    @counts = PeopleList.liker_counts(@likeable)
    @users = paginate(PeopleList.likers(@likeable, kind: @kind).includes(avatar_attachment: :blob), per: 50)
  end
end
