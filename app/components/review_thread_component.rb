# frozen_string_literal: true

class ReviewThreadComponent < Ui::BaseComponent
  def initialize(decision:, viewer:, comments: nil, open: nil)
    @decision = decision
    @viewer = viewer
    @comments = comments || decision.review_comments.with_authors.oldest_first.to_a
    @open = open.nil? ? @comments.any? : open
  end

  def render? = decision.discussable_by?(viewer)

  private

  attr_reader :decision, :viewer, :comments, :open

  def label = comments.any? ? pluralize(comments.size, "comment") : "Add comment"

  def needs_reply? = comments.last&.awaiting_reply? && viewer.id != decision.project.user_id
end
