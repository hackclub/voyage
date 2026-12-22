# frozen_string_literal: true

module Ui
  class ChromeComponent < BaseComponent
    class Link < Data.define(:key, :label, :icon, :href, :active, :place)
      def initialize(key:, label:, icon:, href:, active: false, place: :dock) = super
    end

    def initialize(current_user:, settings:, links: [])
      @current_user = current_user
      @settings = settings
      @links = links
    end

    private

    attr_reader :current_user, :settings, :links

    def chrome? = links.any?

    def signed_in_chrome? = current_user && chrome?

    def dock_links = links.select { |link| link.place == :dock }
    def staff_links = links.select { |link| link.place == :staff }
    def phone_staff_links = dock_links.select { |link| %i[admin fulfilment].include?(link.key) }

    def on_home? = dock_links.any? { |link| link.key == :map && link.active }

    def announcements = @announcements ||= Announcement.feed_for(current_user)

    def announcements_unread? = Announcement.unread_for?(current_user, announcements)

    # Only the map announces unread ones, and not over the walkthrough; everywhere else they wait
    # behind the settings menu.
    def announce?
      return false unless current_user && helpers.controller_name == "home" && helpers.action_name == "overview"
      return false if current_user.tour_seen_at.nil? || helpers.params[:tour].present?

      announcements_unread? || helpers.params[:announcements].present?
    end

    def named? = current_user.username.present?

    def account_href = helpers.profile_path(current_user.username)

    def account_name = named? ? current_user.username : current_user.display_name

    def rung = @rung ||= Keep.rung_for(current_user.xp)

    def level_label
      return "Level #{current_user.level}, top level" unless rung.next_level

      "Level #{current_user.level}, #{rung.to_go} XP to level #{rung.next_level.last}"
    end

    def streak = @streak ||= current_user.streak_days

    def streak_text = streak == 1 ? "1 day" : "#{number_with_delimiter(streak)} days"

    def streak_rule
      minutes = (settings.streak_threshold_seconds / 60.0).round
      "Track #{helpers.pluralize(minutes, 'minute')} on Hackatime in a day to keep your day streak. #{freeze_hint}"
    end

    def freeze_hint
      freezes = current_user.streak_freezes
      return "Each week with a counted day earns you one streak freeze." if freezes.zero?

      "You have #{helpers.pluralize(freezes, 'streak freeze')} left."
    end

    def spendable_coins = @spendable_coins ||= [ current_user.spendable_coins, 0 ].max

    def debt_coins = @debt_coins ||= current_user.debt_coins

    def held_coins = @held_coins ||= current_user.held_coins

    def coins_awaiting_check = @coins_awaiting_check ||= current_user.coins_awaiting_check

    def spendable_gems = @spendable_gems ||= current_user.spendable_gems

    def shells
      return @shells if defined?(@shells)

      @shells = helpers.silver_shells? ? current_user.shells : nil
    end

    def latest_project = @latest_project ||= current_user.projects.real.newest_first.first

    def dev? = Rails.env.development?

    # Every unread row is shown (up to a cap), since opening the panel marks them all read.
    def notifications
      return [] unless current_user

      @notifications ||= current_user.notifications.pinned.newest_first.to_a +
                         current_user.notifications.unpinned.newest_first.includes(:subject)
                                     .limit([ 20, [ unread_count, 100 ].min ].max).select(&:showable?)
    end

    def unread_count = @unread_count ||= current_user ? Notification.badge_count(current_user) : 0

    def pinned_count = @pinned_count ||= current_user ? current_user.notifications.pinned.count : 0

    def alerts_label
      unread_count.zero? ? "Notifications" : "Notifications, #{helpers.pluralize(unread_count, 'unread')}"
    end

    def alert_lines(note)
      safe_join([
        tag.span(note.title, class: "alerts__title"),
        (tag.span(note.body, class: "alerts__body") if note.body.present?),
        tag.span(note.pinned? ? "Pinned" : "#{helpers.time_ago_in_words(note.created_at)} ago", class: "alerts__when")
      ].compact)
    end

    def panel(name, label, modal: false, &block)
      tag.div(class: [ "plate menu-panel", ("menu-panel--modal" if modal) ],
              role: "dialog", tabindex: -1, aria: { label: label },
              data: { menu_target: "panel", panel: name,
                      action: "touchstart->menu#dragStart touchmove->menu#dragMove touchend->menu#dragEnd " \
                              "touchcancel->menu#dragEnd" }, hidden: true) do
        tag.p(label, class: "menu-panel__title") +
          tag.div(capture(&block), class: "plate-scroll")
      end
    end

    def icon_button(icon, panel:, label:, **data)
      topic = { "alerts" => "notifications", "settings" => "settings" }[panel]
      tag.button(type: "button", class: "band__button",
                 aria: { label: label, expanded: false, haspopup: "dialog" },
                 data: { help: topic, menu_target: "button", panel: panel, action: "menu#toggle",
                         menu_panel_param: panel, **data }) do
        safe_join([ render(IconComponent.new(icon, class: "band__button-icon")), (helpers.help_tip(topic) if topic) ].compact)
      end
    end

    def dock_item_classes(link)
      [ "dock__item", "dock__item--#{link.key}", ("is-here" if link.active) ].compact.join(" ")
    end

    # Pages whose GET changes nothing. The map's GET deletes the one-time first_unlock cookie.
    PREFETCHED_DOCK_LINKS = %i[projects shop inventory feed guides].freeze

    def dock_item_data(link)
      data = { dock_target: "item", turbo_prefetch: (true if PREFETCHED_DOCK_LINKS.include?(link.key)) }.compact
      return data unless on_home? && link.key == :map

      data.merge(page: link.key, action: "dock#map")
    end

    def render_dock_item(link)
      link_to link.href, class: dock_item_classes(link),
                        aria: { current: link.active ? "page" : nil },
                        data: dock_item_data(link).merge(help: link.key) do
        safe_join([ render(IconComponent.new(link.icon, class: "dock__icon")),
                    tag.span(link.label, class: "dock__label"), helpers.help_tip(link.key.to_s) ])
      end
    end

    def settings_link(label, href, **options)
      link_to href, class: "settings-link", **options do
        tag.span(label) + render(IconComponent.new(:arrow_right, class: "settings-link__icon"))
      end
    end
  end
end
