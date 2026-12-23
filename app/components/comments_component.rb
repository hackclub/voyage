# frozen_string_literal: true

class CommentsComponent < Ui::BaseComponent
  def initialize(comments:, form_url:, remove_path:, field_id:, viewer:, mentioned: ->(_) { [] },
                 total: nil, more_href: nil, compact: false, collapse_after: nil,
                 maxlength: 500, placeholder: "Add a comment…", empty_message: "No comments yet!")
    @maxlength = maxlength
    @placeholder = placeholder
    @empty_message = empty_message
    @comments = comments
    @form_url = form_url
    @remove_path = remove_path
    @field_id = field_id
    @viewer = viewer
    @mentioned = mentioned
    @total = total
    @more_href = more_href
    @compact = compact
    @collapse_after = collapse_after
  end

  private

  attr_reader :comments, :form_url, :remove_path, :field_id, :viewer, :more_href, :compact,
              :maxlength, :placeholder, :empty_message

  def can_write? = viewer.present? && viewer.onboarded?

  def total = @total || comments.size

  def hidden_count = [ total - comments.size, 0 ].max

  def latest_comments = @collapse_after ? comments.to_a.last(@collapse_after) : comments

  def earlier_comments = @collapse_after ? comments.to_a[0...-@collapse_after] : []

  def comment_item(comment)
    CommentComponent.new(comment: comment, viewer: viewer, remove_path: remove_path, body_html: body_html(comment))
  end

  def body_html(comment) = MarkdownText.render(Mentions.link(comment.body, @mentioned.call(comment)))
end
