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

  # Members type things like `<canvas>` and `#1` as plain text, so tags are escaped instead of dropped.
  MEMBER_OPTIONS = OPTIONS.except(:filter_html).merge(escape_html: true).freeze
  MEMBER_EXTENSIONS = EXTENSIONS.merge(space_after_headers: true).freeze

  FENCED_CODE = /^ {0,3}```[^`\n]*\n.*?(?:^ {0,3}```|\z)|^ {0,3}~~~[^~\n]*\n.*?(?:^ {0,3}~~~|\z)/m
  CODE = /#{FENCED_CODE}|``[^\n]+?``|`[^`\n]+`/

  # Redcarpet needs a blank line above a table, and reads dashes right under text as a heading underline.
  TABLE_DIVIDER = /(?=[^|\n]*\|) {0,3}\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/
  TEXT_ABOVE_TABLE = /^([^\n]*\S[^\n]*)\n(?=[^|\n]*\|[^\n]*\n#{TABLE_DIVIDER})/
  TEXT_ABOVE_DASHES = /^([^\n]*\S[^\n]*)\n(?= {0,3}-+[ \t]*$)/

  # Redcarpet drops the typed number of a list item, so it goes through as a marker that `finish_lists` removes.
  # Lines with a pipe are skipped because the marker would add a cell to a table row.
  NUMBERED_ITEM = /^([ \t>]*(\d{1,9})\.[ \t]+(?!```|~~~)[^|\n]*[^|\s])(?=[ \t]*$)/
  NUMBER_MARKER = / ?\u{E000}(\d+)\u{E001}/
  CHECKBOX = /\A\s*\[([ xX])\](?:\s+|\z)/

  # `**text **` and `~~text ~~`, which Redcarpet leaves unformatted because of the space before the closing marker.
  SPACE_BEFORE_CLOSER = /(?<![^\s(*_~])(\*\*|~~)(?=\S)(?!\1)((?:(?!\1)[^\n])+?)([ \t]{1,4})\1(?!\1)/
  SINGLE_TILDES = /(?<![^\s(])~(?=[^\s~])([^~\n]*[^\s~])~(?![\w~])/

  def self.outside_code(text, code: CODE)
    text.split(/(#{code})/).each_with_index.map { |part, i| i.odd? ? part : yield(part) }.join
  end

  def self.parser
    @parser ||= Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(**MEMBER_OPTIONS), **MEMBER_EXTENSIONS)
  end

  def self.document_parser
    @document_parser ||= Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(**DOCUMENT_OPTIONS), **EXTENSIONS)
  end

  def self.announcement_parser
    @announcement_parser ||= Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(**ANNOUNCEMENT_OPTIONS), **EXTENSIONS)
  end

  def self.render_announcement(text)
    return "".html_safe if text.blank?

    sanitize_admin(announcement_parser.render(text.to_s))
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

    typed = text.to_s.delete("\u{E000}\u{E001}").gsub(/\r\n?/, "\n")
    inline = outside_code(typed) do |prose|
      prose.gsub(SPACE_BEFORE_CLOSER, '\1\2\1\3').gsub(SINGLE_TILDES, '~~\1~~')
    end
    source = outside_code(inline, code: FENCED_CODE) do |prose|
      prose.gsub(TEXT_ABOVE_TABLE, "\\1\n\n").gsub(TEXT_ABOVE_DASHES, "\\1\n\n")
           .gsub(NUMBERED_ITEM, "\\1 \u{E000}\\2\u{E001}")
    end
    html = SANITIZER.sanitize(parser.render(source), tags: SAFE_TAGS, attributes: SAFE_ATTRIBUTES)
    finish_lists(html).gsub(NUMBER_MARKER, "").html_safe
  end

  # Runs after the sanitizer, so members can't produce any other `input`.
  def self.finish_lists(html)
    return html unless html.include?("<li")

    fragment = Nokogiri::HTML5.fragment(html)
    fragment.css("ol").each do |list|
      number = list.xpath("./li[1]/node()[not(self::ol or self::ul)]").text[NUMBER_MARKER, 1]
      list["start"] = number.to_i.to_s if number && number.to_i != 1
    end
    fragment.css("li").each { |item| add_checkbox(item) }
    fragment.to_html
  end

  def self.add_checkbox(item)
    first = item.children.first
    first = first.children.first if first&.name == "p"
    return unless first&.text? && (box = first.content.match(CHECKBOX))

    done = box[1] != " "
    first.content = box.post_match
    first.before(%(<input type="checkbox" disabled#{" checked" if done} aria-label="#{done ? "Done" : "Not done"}">))
    item["class"] = "task-item"
  end
  private_class_method :finish_lists, :add_checkbox

  # `safe_links_only` drops relative links, so a link to another imported file (`setup.md`) becomes the
  # guide with that slug.
  DOC_LINK = %r{(?<!!)\[([^\]]*)\]\((?![a-z][a-z0-9+.-]*:|/)([^)\s#]+)\.md(#[^)\s]*)?\)}i

  def self.render_document(text)
    return "".html_safe if text.blank?

    linked = text.to_s.gsub(DOC_LINK) { "[#{$1}](/guides/#{File.basename($2).downcase}#{$3})" }
    sanitize_admin(document_parser.render(linked))
  end

  def self.document_headings(text)
    return [] if text.blank?

    Nokogiri::HTML5.fragment(render_document(text)).css("h2, h3").map do |node|
      { level: node.name.delete_prefix("h").to_i, id: node["id"], text: node.text.strip }
    end
  end
end
