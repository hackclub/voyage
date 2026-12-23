# frozen_string_literal: true

class ReviewThreadComponent < Ui::BaseComponent
  def self.field_id(decision) = "review_decision_#{decision.id}_comment_body"

  # `updated:` is for a thread sent back after a change: it stays open and takes the focus its old button had.
  def initialize(decision:, viewer:, comments: nil, updated: false)
    @decision = decision
    @viewer = viewer
    @comments = comments || decision.review_comments.with_authors.oldest_first.to_a
    @updated = updated
  end

  def render? = decision.discussable_by?(viewer)

  private

  attr_reader :decision, :viewer, :comments, :updated

  def open = updated || comments.any?

  def label = comments.any? ? pluralize(comments.size, "comment") : "Reply"

  def owner? = viewer.id == decision.project.user_id

  def needs_reply? = comments.last&.awaiting_reply? && !owner?

  def readers_note
    reader = owner? ? "you" : decision.project.user.display_name
    "Only #{reader} and reviewers can read this."
  end
end
