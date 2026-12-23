# frozen_string_literal: true

module NotificationsHelper
  NOTIFICATION_ICONS = {
    "review" => :star, "delivery" => :archive_box, "streak" => :streak, "comment" => :chat_bubble,
    "mention" => :chat_bubble, "circuit" => :circuit, "like" => :heart, "follow" => :user,
    "welcome" => :sailboat, "coins" => :coin, "campaign" => :flag, "message" => :megaphone,
    "project" => :folder, "identity" => :shield, "hackatime" => :link, "nudge" => :bell
  }.freeze

  def notification_icon(note)
    tag.span(render(Ui::IconComponent.new(NOTIFICATION_ICONS.fetch(note.kind, :bell), width: 18, height: 18)),
             class: "alerts__icon alerts__icon--#{note.kind}", aria: { hidden: true })
  end
end
