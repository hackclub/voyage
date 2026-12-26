# frozen_string_literal: true

# 404 rather than 403 for a hidden devlog or comment: whether it exists is not the requester's business.
module Likeables
  extend ActiveSupport::Concern

  private

  def set_likeable
    ids = request.path_parameters
    type = Like::LIKEABLE_TYPES.find { ids.key?(:"#{it.underscore}_id") }
    @likeable = type.constantize.find_by(id: ids[:"#{type.underscore}_id"])
    raise ActionController::RoutingError, "Not Found" unless @likeable&.publicly_viewable?
  end
end
