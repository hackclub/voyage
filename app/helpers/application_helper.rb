# frozen_string_literal: true

module ApplicationHelper
  include Hours

  Link = Ui::ChromeComponent::Link

  SOUNDS = { press: "press.mp3", blip: "blip.ogg", talk: "talk.ogg", train: "train.mp3",
             waves: "waves.mp3", lightwaves: "lightwaves.mp3", yippee: "yippee.mp3" }.freeze

  def paste_shortcut
    request.user_agent.to_s.include?("Mac") ? "⌘V" : "Ctrl+V"
  end

  # A sound whose file is not in the load path is left out rather than raising on every page.
  def sound_meta_tags
    tags = SOUNDS.filter_map do |name, file|
      tag.meta(name: "sound-#{name}", content: asset_path(file)) if Rails.application.assets.load_path.find(file)
    end
    safe_join(tags, "\n")
  end

  # Docs are database records, so a slug can be missing or outside the viewer's audience.
  def guide_link(slug, label, new_tab: false, **options)
    return unless guide_slugs.include?(slug)

    options[:class] = class_names("link whitespace-nowrap", options[:class])
    options.merge!(target: "_blank", rel: "noopener") if new_tab
    link_to label, doc_path(slug), options
  end

  def admin_back_to(label, href)
    @admin_back = [ label, href ]
  end

  # Reviewers share the admin layout but can't open the admin root.
  def admin_back
    return @admin_back if @admin_back
    return [ "Admin", admin_root_path ] if current_user&.admin?

    [ "Review queue", review_root_path ] unless current_page?(review_root_path)
  end

  def dirty_form_data(record, controller: nil)
    { controller: token_list(controller, "dirty-form"),
      action: "input->dirty-form#mark change->dirty-form#mark",
      dirty_form_dirty_value: record.errors.any? }
  end

  def dialog_error(message)
    tag.p(message, role: "alert", class: "text-sm font-semibold text-red-700")
  end

  def currency_icon(kind)
    render Ui::IconComponent.new(kind, class: "currency-icon")
  end

  def region_sigil(region, **options)
    return unless region&.dig("sigil")

    icon = region["icon"] || region["sigil"]
    tag.span(class: token_list("sigil", options[:class]), aria: { hidden: true },
             style: "--sigil: url(#{image_path("landing/#{icon}.png")})")
  end

  def page_column_classes
    "page-column w-full"
  end
  def dock_links
    home = controller_name == "home" || controller_name == "map_regions"
    journal = home && HomeBook::PAGES.key?(params[:book])
    map = Link.new(key: :map, label: "Map", icon: :map, href: overview_path, active: home && !journal)
    shop = Link.new(key: :shop, label: "Shop", icon: :shop, href: shop_path, active: controller_path == "shop")
    feed = Link.new(key: :feed, label: "Feed", icon: :newspaper, href: feed_path, active: controller_name == "feed")
    guides = Link.new(key: :guides, label: "Guides", icon: :docs, href: docs_path,
                      active: controller_name == "docs" && !admin_area?)
    return [ map, shop, feed, guides ] unless signed_in?

    links = [
      map,
      Link.new(key: :projects, label: "Projects", icon: :folder, href: projects_path,
              active: controller_name == "projects" && !admin_area? && !review_area?),
      shop,
      Link.new(key: :inventory, label: "Inventory", icon: :archive_box, href: inventory_path,
              active: controller_name == "inventory"),
      feed,
      guides
    ]
    links << Link.new(key: :admin, label: "Admin", icon: :admin, href: admin_root_path,
                    active: admin_area? || review_area?) if can_review?
    links << Link.new(key: :fulfilment, label: "Fulfilment", icon: :paper_airplane, href: fulfilment_root_path,
                    active: controller_path.start_with?("fulfilment")) if current_user.can_fulfil? && !can_review?
    links
  end

  def admin_links
    links = []
    links << { group: "Review", label: "Review", glyph: "⚖", href: review_root_path } if can_review?
    links << { group: "Review", label: "Earnings", glyph: "$", href: review_earnings_path } if can_review?
    return links unless admin?

    links + [
      { group: "Review", label: "Projects", glyph: "✉", href: admin_projects_path },
      { group: "Review", label: "Unified DB", glyph: "⇈", href: review_unified_reviews_path },
      { group: "People", label: "Users", glyph: "☗", href: admin_users_path },
      { group: "People", label: "Stats", glyph: "↗", href: admin_stats_path },
      { group: "People", label: "Audit log", glyph: "⌕", href: admin_audit_log_path },
      { group: "Shop", label: "Shop", glyph: "◈", href: admin_shop_items_path },
      { group: "Shop", label: "Fulfilment", glyph: "✈", href: fulfilment_root_path },
      { group: "Content", label: "Campaigns", glyph: "⚑", href: admin_campaigns_path },
      { group: "Content", label: "Circuits", glyph: "◎", href: admin_circuits_path },
      { group: "Content", label: "Docs", glyph: "☰", href: admin_docs_path },
      { group: "Content", label: "Announcements", glyph: "✎", href: admin_announcements_path },
      { group: "Content", label: "Slack drops", glyph: "✚", href: admin_slack_drops_path },
      { group: "Content", label: "Message boats", glyph: "⛵", href: admin_message_boats_path },
      { group: "Settings", label: "Config", glyph: "⚙", href: admin_config_path }
    ]
  end

  UNIFIED_REVIEW_BADGES = {
    reverted: [ "Reverted", :red ], not_exported: [ "Not exported", :neutral ], returned: [ "Returned", :red ],
    submitted: [ "Submitted", :green ], awaiting_second_pass: [ "Awaiting second pass", :gold ]
  }.freeze

  def unified_review_state(review) = UNIFIED_REVIEW_BADGES.fetch(review.state)

  def admin_area? = controller_path.start_with?("admin/")

  def review_area? = controller_path.start_with?("review/")

  ROLE_TONES = { reviewer: :grape, admin: :gold, super_admin: :red,
                 fulfiller: :green }.freeze

  def user_link(user, **options)
    return "Deleted user" if user.blank?
    return user.display_name unless user.profile_visible?

    options[:class] = class_names("link", options[:class])
    link_to user.display_name, profile_path(user.username), **options
  end

  def profile_host = Rails.application.config.app_url.sub(%r{\Ahttps?://}, "")

  def slack_profile_url(user)
    return nil if user&.slack_id.blank?

    "https://hackclub.slack.com/team/#{user.slack_id}"
  end

  def role_badge(user)
    return if user.nil? || user.role_participant?

    render Ui::BadgeComponent.new(user.role_label, tone: ROLE_TONES.fetch(user.role.to_sym, :neutral))
  end

  def devlog_wait(project)
    waiting = project.devlogs_awaiting_review.count
    return if waiting.zero?

    "#{waiting} #{'update'.pluralize(waiting)} waiting for review. Count or reject each one before approving."
  end

  def provider_button_options(provider)
    back = { back: 1 } if provider.to_s.in?(%w[hackatime lapse])
    { href: auth_request_path(provider: provider, **back.to_h), method: :post,
      form: { data: { turbo: false } } }
  end

  def provider_form_options(provider)
    { url: auth_request_path(provider: provider), method: :post,
      data: { turbo: false } }
  end

  STATUS_BADGES = {
    "draft" => [ "Draft", :neutral ],
    "submitted" => [ "In review", :gold ],
    "rejected" => [ "Rejected", :red ],
    "approved" => [ "Approved", :green ]
  }.freeze

  def project_screenshot_tag(project, cover: nil, **options)
    return image_tag(project.screenshot_card, alt: "Screenshot of #{project.title}", **options) if project.screenshot_viewable?
    return image_tag(cover, alt: "", **options) if cover

    image_tag("screenshot_placeholder.svg", alt: "", width: 1600, height: 1000, **options)
  end

  def short_time_ago(time)
    seconds = (Time.current - time).to_i
    if seconds < 1.hour then "#{[ seconds / 60, 1 ].max}m ago"
    elsif seconds < 1.day then "#{seconds / 1.hour}h ago"
    else "#{seconds / 1.day}d ago"
    end
  end

  def status_badge(project, position: nil, coins: 0, **options)
    label, tone =
      if project.tutorial?
        project.approved? ? [ "Tutorial finished", :green ] : [ "Practice", :neutral ]
      else
        status_words(project, position: position, coins: coins)
      end
    render Ui::BadgeComponent.new(label, tone: tone, **options)
  end

  # Visitors see whether a project shipped, never its review verdict or payout state.
  def public_status_badge(project, **options)
    return status_badge(project, **options) if project.tutorial?

    label, tone = project.draft? ? [ "Draft", :neutral ] : [ "Shipped", :green ]
    render Ui::BadgeComponent.new(label, tone: tone, **options)
  end

  private def status_words(project, position:, coins:)
    label, tone = STATUS_BADGES.fetch(project.status, [ project.status.humanize, :neutral ])
    label =
      case project.reward_state
      when :submitted then position ? "#{label}, #{position.ordinalize} in queue" : label
      when :awaiting_release then "#{label}, awaiting fraud check"
      when :released then coins.positive? ? "#{label}, #{number_with_delimiter(coins)} coins paid" : label
      else label
      end
    [ label, tone ]
  end

  def project_tag_badges(project)
    return if project.project_type.blank?

    badges = [ render(Ui::BadgeComponent.new(project.project_type.humanize,
                                             tone: project.hardware? ? :grape : :gold)) ]
    badges += project.platform_labels.map { |label| render Ui::BadgeComponent.new(label) }
    safe_join(badges, " ")
  end

  def ship_tone(ship)
    return "waiting" unless ship.decided?

    ship.approved? ? "approved" : "rejected"
  end

  def waiting_for(project)
    project.shipped_at.present? ? time_ago_in_words(project.shipped_at).delete_prefix("about ") : "—"
  end

  def review_group_label(project, group, reship_ids)
    case group
    when "type" then project.project_type&.humanize || "No type"
    when "ship" then reship_ids.include?(project.id) ? "Reships" : "First ships"
    end
  end

  # Consecutive projects sharing a group label; one run when ungrouped.
  def review_groups(projects, group, reship_ids)
    projects.chunk_while do |a, b|
      review_group_label(a, group, reship_ids) == review_group_label(b, group, reship_ids)
    end
  end

  BLURB_CHARS_PER_LINE = 50
  BLURB_LINES = 4

  def blurb_clamps?(text, per_line: BLURB_CHARS_PER_LINE, lines: BLURB_LINES)
    text.to_s.split("\n", -1).sum { |line| [ (line.length / per_line.to_f).ceil, 1 ].max } > lines
  end

  def absolute_url(path)
    return path if path.to_s.start_with?("http://", "https://")

    URI.join(root_url, path).to_s
  end

  # No name, no email, no school: nothing that identifies the person behind the character.
  def profile_description(user)
    parts = [ "#{pluralize(user.coins, 'coin')} earned" ]
    parts << "#{pluralize(ShipSnapshot.listed.where(projects: { user_id: user.id }).count, 'submission')} approved"
    parts << "#{user.counted_hours} hours counted"

    "#{parts.to_sentence.upcase_first}."
  end

  def hours(seconds) = "#{super}h"

  def short_date(date) = date.present? ? date.to_date.strftime("%-d %b %Y") : "—"

  def review_queue_line(wait_hours)
    return unless wait_hours

    wait = wait_hours < 36 ? pluralize([ wait_hours, 1 ].max, "hour") : pluralize((wait_hours / 24.0).round, "day")
    "Reviews usually take about #{wait} right now."
  end

  def hours_words(seconds)
    hours, rest = seconds.to_i.divmod(3600)
    minutes = rest / 60
    return "#{minutes}m" if hours.zero?

    minutes.zero? ? "#{hours}h" : "#{hours}h #{minutes}m"
  end

  def exact_time_words(seconds)
    minutes, secs = seconds.to_i.divmod(60)
    return "#{secs}s" if minutes.zero?

    secs.zero? ? hours_words(seconds) : "#{hours_words(seconds)} #{secs}s"
  end

  def page_footer_classes
    "page-column page-column--footer mt-auto w-full"
  end
end
