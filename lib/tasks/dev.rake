# frozen_string_literal: true

namespace :dev do
  SEED_FEED_PREFIX = "ident!seed-feed-"

  desc "Add fake members with projects, devlogs, likes, comments and follows. FOLLOWER=username follows some of them."
  task seed_feed: :environment do
    abort "dev:seed_feed only runs in development." unless Rails.env.development?

    rng = Random.new(42)
    count = ENV.fetch("USERS", 80).to_i
    # Every project shares one blob so a reseed uploads nothing.
    screenshot = ActiveStorage::Blob.where(filename: "placeholder.png").order(:id).first ||
                 ActiveStorage::Blob.create_and_upload!(io: Rails.root.join("db/seeds/placeholder.png").open,
                                                        filename: "placeholder.png", content_type: "image/png")

    names = %w[ash bramble cinder dusk ember fern gale hollow ivy juniper kestrel lumen moss nettle onyx pike quill
               rook sable thistle umber vale wren yarrow zephyr]
    topics = [ "a habit tracker", "a pixel art editor", "a Discord bot", "a weather station", "a chess engine",
               "a synth in the browser", "a CLI todo app", "a Game Boy emulator", "a recipe scraper", "a mechanical keyboard",
               "a portfolio site", "a bus arrival board", "a markdown notes app", "a roguelike", "a plant watering robot" ]
    devlog_lines = [ "Got the core loop working end to end, next up is saving state between sessions.",
                     "Rewrote the renderer, it is about three times faster now and the code is half the size.",
                     "Spent most of today fighting CSS grid. Won in the end. Mobile layout finally works.",
                     "Added tests for the parser and found two bugs I did not know about.",
                     "Shipped dark mode and a settings page. Friends tried it and found a crash on Safari, fixing tomorrow.",
                     "Wired up the API and cached responses so it stops hitting the rate limit.",
                     "Soldered the second board. The first one had a short I could not track down.",
                     "Refactored the state into one store. Undo and redo came almost for free after that.",
                     "Drew a new tileset and animated the player sprite, eight frames per direction.",
                     "Deployed it on a cheap VPS, set up HTTPS, and wrote a README with screenshots." ]
    comment_lines = [ "This looks great!", "How did you handle the caching?", "The animation is so smooth.",
                      "Can't wait to try it.", "Nice progress since last time.", "What library are you using for this?",
                      "That bug sounds painful, glad you found it.", "Love the colours." ]

    users = Array.new(count) do |i|
      name = "#{names[i % names.size]}#{i}"
      User.find_or_create_by!(hca_id: "#{SEED_FEED_PREFIX}#{i}") do |user|
        user.assign_attributes(name: name.capitalize, email: "#{name}@seed.example.com", username: name,
                               onboarding_step: :done, ysws_eligible: true, verification_status: "verified",
                               tour_seen_at: Time.current, devlog_tour_seen_at: Time.current)
      end
    end

    projects = users.flat_map do |user|
      Array.new(rng.rand(1..2)) do |n|
        title = "#{topics[rng.rand(topics.size)].delete_prefix('a ').split.map(&:capitalize).join(' ')} #{n + 1}"
        user.projects.find_or_initialize_by(title: title).tap do |project|
          next unless project.new_record?

          project.assign_attributes(description: "#{user.name} is building #{topics.sample(random: rng)}.",
                                    repo_url: "https://github.com/#{user.username}/#{title.parameterize}",
                                    demo_url: "https://#{title.parameterize}.example.com",
                                    project_type: :software, platforms: %w[web], bypass_submission_lock: true)
          project.screenshot.attach(screenshot)
          project.save!
          project.hackatime_links.create!(hackatime_project_name: "#{title.parameterize}-#{project.id}")
        end
      end
    end

    devlogs = projects.flat_map do |project|
      next [] if project.devlogs.exists?

      link = project.hackatime_links.first
      Array.new(rng.rand(1..5)) do
        link.update!(counted_seconds: link.counted_seconds + (Devlog::SECONDS_PER_COIN * Devlog::MAX_COINS))
        project.reload
        Devlog.create!(project: project, body: devlog_lines.sample(random: rng))
      end
    end
    devlogs.each { |devlog| devlog.update_columns(created_at: rng.rand(0.0..10.0).days.ago) }

    devlogs.each do |devlog|
      others = users - [ devlog.user ]
      others.sample(rng.rand(0..10), random: rng).each { |liker| Like.create!(liker: liker, likeable: devlog) }
      others.sample(rng.rand(0..3), random: rng).each do |author|
        DevlogComment.create!(devlog: devlog, author: author, body: comment_lines.sample(random: rng))
      end
    end

    users.each do |user|
      (projects.reject { |p| p.user == user }).sample(3, random: rng).each do |project|
        Follow.find_or_create_by!(follower: user, followable: project)
      end
    end

    if (follower = ENV["FOLLOWER"].presence && User.find_by(username: ENV["FOLLOWER"]))
      projects.sample(10, random: rng).each { |project| Follow.find_or_create_by!(follower: follower, followable: project) }
      users.sample(5, random: rng).each { |user| Follow.find_or_create_by!(follower: follower, followable: user) }
    end

    users.last(2).first.update_column(:suspended_at, Time.current)
    users.last.update_column(:hackatime_trust_level, User::HACKATIME_BANNED_LEVEL)

    puts "Seeded #{users.size} users, #{projects.size} projects, #{devlogs.size} devlogs. " \
         "#{users.last(2).map(&:username).join(' and ')} are suspended / Hackatime banned and should not appear."
  end

  desc "Remove everything dev:seed_feed added."
  task unseed_feed: :environment do
    abort "dev:unseed_feed only runs in development." unless Rails.env.development?

    users = User.where("hca_id LIKE ?", "#{SEED_FEED_PREFIX}%")
    projects = Project.where(user: users)
    devlogs = Devlog.where(project: projects)
    comments = DevlogComment.where(author: users).or(DevlogComment.where(devlog: devlogs))
    ActiveRecord::Base.transaction do
      Like.where(liker: users).or(Like.where(likeable_type: "Devlog", likeable_id: devlogs.select(:id)))
          .or(Like.where(likeable_type: "DevlogComment", likeable_id: comments.select(:id))).delete_all
      Follow.where(follower: users).or(Follow.where(followable: users))
            .or(Follow.where(followable_type: "Project", followable_id: projects.select(:id))).delete_all
      comments.delete_all
      Mention.where(mentionable: users).delete_all
      Notification.where(user: users).delete_all
      ProjectEvent.where(project: projects).delete_all
      devlogs.delete_all
      HackatimeLink.where(project: projects).delete_all
      ProjectCheckRun.where(project: projects).delete_all
      ActiveStorage::Attachment.where(record_type: "Project", record_id: projects.select(:id)).delete_all
      projects.delete_all
      CampaignEnrollment.where(user: users).delete_all
      ActivityDay.where(user: users).delete_all
      count = users.delete_all
      puts "Removed #{count} seeded users and their work."
    end
  end
end
