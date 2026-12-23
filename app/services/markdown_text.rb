# frozen_string_literal: true

# `no_images`: devlogs use an upload field instead, since a remote image is a tracking request to
# a URL the writer chose.
class MarkdownText
  OPTIONS = {
    filter_html: true,
    no_images: true,
    no_styles: true,
    safe_links_only: true,
    hard_wrap: true,
    link_attributes: { rel: "nofollow noopener", target: "_blank" }
  }.freeze

  EXTENSIONS = {
    autolink: true,
    fenced_code_blocks: true,
    strikethrough: true,
    tables: true,
    no_intra_emphasis: true,
    lax_spacing: true
  }.freeze

  # Docs are long-form: a lone newline is a soft wrap, and headings get ids so a section can be linked to.
  # They're written by admins, so images are allowed.
  DOCUMENT_OPTIONS = OPTIONS.merge(hard_wrap: false, with_toc_data: true, no_images: false).freeze

  # Announcements are written by admins, so images they chose are allowed.
  ANNOUNCEMENT_OPTIONS = OPTIONS.merge(no_images: false).freeze

  def self.parser
    @parser ||= Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(**OPTIONS), **EXTENSIONS)
  end

  def self.document_parser
    @document_parser ||= Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(**DOCUMENT_OPTIONS), **EXTENSIONS)
  end

  def self.announcement_parser
    @announcement_parser ||= Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(**ANNOUNCEMENT_OPTIONS), **EXTENSIONS)
  end

  def self.render_announcement(text)
    return "".html_safe if text.blank?

    HackclubEmoji.render_html(sanitize_admin(announcement_parser.render(text.to_s)))
  end

  # filter_html is not a sanitizer, so the output is also allowlisted.
  SAFE_TAGS = (Rails::HTML5::SafeListSanitizer.allowed_tags.to_a - %w[img]).concat(%w[table thead tbody tr th td]).freeze
  SAFE_ATTRIBUTES = Rails::HTML5::SafeListSanitizer.allowed_attributes.to_a.concat(%w[rel target align]).freeze
  ADMIN_TAGS = (SAFE_TAGS + %w[img]).freeze
  # Redcarpet aligns table cells with a style attribute; the sanitizer keeps only allowlisted CSS properties in it.
  ADMIN_ATTRIBUTES = (SAFE_ATTRIBUTES + %w[id style]).freeze
  SANITIZER = Rails::HTML5::SafeListSanitizer.new

  def self.sanitize_admin(html)
    SANITIZER.sanitize(html, tags: ADMIN_TAGS, attributes: ADMIN_ATTRIBUTES).html_safe
  end

  def self.render(text)
    return "".html_safe if text.blank?

    html = SANITIZER.sanitize(parser.render(text.to_s), tags: SAFE_TAGS, attributes: SAFE_ATTRIBUTES)
    HackclubEmoji.render_html(html)
  end

  # `safe_links_only` drops relative links, so a link to another imported file (`setup.md`) becomes the
  # guide with that slug.
  DOC_LINK = %r{(?<!!)\[([^\]]*)\]\((?![a-z][a-z0-9+.-]*:|/)([^)\s#]+)\.md(#[^)\s]*)?\)}i

  def self.render_document(text)
    return "".html_safe if text.blank?

    linked = text.to_s.gsub(DOC_LINK) { "[#{$1}](/guides/#{File.basename($2).downcase}#{$3})" }
    HackclubEmoji.render_html(sanitize_admin(document_parser.render(linked)))
  end

  def self.document_headings(text)
    return [] if text.blank?

    Nokogiri::HTML5.fragment(render_document(text)).css("h2, h3").map do |node|
      { level: node.name.delete_prefix("h").to_i, id: node["id"], text: node.text.strip }
    end
  end
end
