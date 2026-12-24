# frozen_string_literal: true

# Mentions are resolved against real usernames at write time, so a later rename or a made-up
# name never turns into a link.
module Mentions
  PATTERN = /(?<![\w@\/])@(#{Usernames::HTML_PATTERN})(?![\w-])/
  # Each mention is a Slack DM, so a comment listing many usernames would message all of them.
  LIMIT = 5

  def self.names_in(text)
    text.to_s.scan(PATTERN).flatten.map { |name| Usernames.normalize(name) }.compact.uniq.first(LIMIT)
  end

  def self.users_in(text)
    names = names_in(text)
    return User.none if names.empty?

    User.where(username: names)
  end

  # The body is markdown filtered of HTML, so the link has to be written as markdown too.
  def self.link(text, users)
    return text.to_s if users.blank?

    by_name = users.select(&:profile_visible?).index_by(&:username)
    MarkdownText.outside_code(text.to_s) do |prose|
      prose.gsub(PATTERN) do |match|
        user = by_name[Usernames.normalize(Regexp.last_match(1))]
        user ? "[@#{user.username}](#{routes.profile_path(user.username)})" : match
      end
    end
  end

  def self.record!(record, text:, author:)
    # The limit counts every edit too, or swapping the names on each edit would message five new people every time.
    remaining = LIMIT - Mention.where(mentioner: record).count
    return if remaining <= 0

    # `and`, not `merge`: merge would replace the username list with publicly_visible's username condition.
    users_in(text).and(User.publicly_visible).where.not(id: author&.id).find_each do |user|
      break if remaining <= 0
      next unless record.mention!(user)

      remaining -= 1

      path = record.mention_path
      Notification.record!(
        user: user, actor: author, kind: :mention, subject: record,
        title: "#{author.display_name} mentioned you",
        body: text.to_s.truncate(140), path: path
      )
      Notices.mention(user, by: author, path: path, text: text,
                      where: "a #{record.model_name.human.downcase}")
    end
  end

  def self.routes = Rails.application.routes.url_helpers
end
