# frozen_string_literal: true

class CommentComponent < Ui::BaseComponent
  def initialize(comment:, viewer:, remove_path:, body_html:, reactions:)
    @comment = comment
    @viewer = viewer
    @remove_path = remove_path
    @body_html = body_html
    @reactions = reactions
  end

  private

  attr_reader :comment, :viewer, :remove_path, :body_html, :reactions
end
