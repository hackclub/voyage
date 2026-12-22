# frozen_string_literal: true

module HackclubEmoji
  HOST = "https://emoji.hackclub.community"
  TOKEN = /:([A-Za-z0-9_+-]+):/

  def self.render(text)
    parts = text.to_s.split(TOKEN, -1)
    helpers.safe_join(parts.each_with_index.map do |part, index|
      index.even? ? ERB::Util.html_escape(part) : image(part)
    end)
  end

  def self.render_html(html)
    fragment = Nokogiri::HTML5.fragment(html.to_s)
    fragment.xpath(".//text()").each do |node|
      next unless node.text.match?(TOKEN)

      node.replace(Nokogiri::HTML5.fragment(render(node.text)))
    end
    fragment.to_html.html_safe
  end

  def self.image(code)
    helpers.tag.img(src: "#{HOST}/:#{code}", alt: "", aria: { hidden: "true" },
          width: 20, height: 20, class: "hackclub-emoji")
  end
  private_class_method :image

  def self.helpers
    ActionController::Base.helpers
  end
  private_class_method :helpers
end
