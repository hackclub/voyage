# frozen_string_literal: true

module Review
  class BaseController < ApplicationController
    before_action :require_reviewer!
    layout "admin"

    QUEUE_PARAMS = %i[list q type platform ship sort group mine page].freeze

    helper_method :review_queue_params

    private

    def review_project = Project.not_draft.find(params[:project_id])

    # The queue view a reviewer came from, carried through project links and back again.
    # Every value is a string, because some callers write them into hidden fields.
    def review_queue_params
      params.permit(*QUEUE_PARAMS).to_h.merge("platform" => review_queue.platform_filter.join(",")).compact_blank
    end

    def queue_ids
      waiting = tag_filtered(Project.awaiting_review).where.not(user: current_user).claimable_by(current_user)
      arranged(waiting).pluck(:id)
    end

    # The project after `current` in the reviewer's queue order, wrapping round to the start.
    # Pass `ids` read before `current` left the queue, or `current`'s place is lost.
    def next_in_queue(after:, ids: queue_ids)
      at = ids.index(after.id)
      ordered = at ? ids[(at + 1)..] + ids[...at] : ids
      Project.find_by(id: (ordered - [ after.id ]).first)
    end

    def review_queue = @review_queue ||= ReviewQueue.new(current_user, params)

    def arranged(relation) = review_queue.arrange(relation)

    # The view reads the chosen options to fill in its filter form.
    def tag_filtered(relation)
      @sort, @group, @query = review_queue.sort, review_queue.group, review_queue.query
      @type_filter, @platform_filter = review_queue.type_filter, review_queue.platform_filter
      @ship_filter = review_queue.ship_filter
      review_queue.filter(relation)
    end
  end
end
