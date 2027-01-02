ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"

# The suite wipes whatever database it connects to, so refuse to run unless
# that database is clearly a test one.
config = ActiveRecord::Base.connection_db_config
unless config.configuration_hash[:database].to_s.end_with?("_test")
  abort <<~MESSAGE
    Refusing to run the test suite against #{config.env_name.inspect} database
    #{config.configuration_hash[:database].inspect}. The suite wipes the
    database it connects to. Check DATABASE_URL / TEST_DATABASE_URL and
    config/database.yml.
  MESSAGE
end

require "rails/test_help"
require "webmock/minitest"

WebMock.disable_net_connect!(allow_localhost: true)

OmniAuth.config.test_mode = true

Dialogue.paths << Rails.root.join("test/fixtures/scenes")

module ActiveSupport
  class TestCase
    # More than four headless Firefox instances starve each other and system tests time out.
    parallelize(workers: 4)

    setup do
      OmniAuth.config.mock_auth.clear
      Setting.delete_all
      ActiveStorage::Current.url_options = { host: "example.com" }

      Rails.application.config.rate_limit_store.clear
      SafeHttp.resolver = ->(_host) { [ "93.184.216.34" ] }

      stub_hackatime_projects([])
      stub_hackatime_hours(0)
      stub_hackatime_ai_seconds(0)
      stub_hca_me(status: 401)
      stub_lapse_project_timelapses([])
      stub_ships_list([])
      stub_request(:get, ships_url("/ships/lookup")).with(query: hash_including({}))
        .to_return(status: 200, body: { data: { exists: false, ships: [], related: [] } }.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    def ships_url(path) = "#{Rails.application.config.ships.base_url}#{path}"

    def stub_ships_list(ships, **filters)
      stub_request(:get, ships_url("/ships")).with(query: hash_including(filters.transform_keys(&:to_s)))
        .to_return(status: 200, body: { data: ships, pagination: { next_cursor: nil, has_more: false } }.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    def stub_ships_lookup(code_url, ships, related: [])
      stub_request(:get, ships_url("/ships/lookup")).with(query: { "code_url" => code_url })
        .to_return(status: 200, body: { data: { exists: ships.any?, ships: ships, related: related } }.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    # Approving checks every timelapse in the ship window has a LapseClassification.
    def stub_lapse_project_timelapses(rows)
      stub_request(:get, "#{Rails.application.config.lapse.base_url}/api/hackatime/timelapsesForProject")
        .with(query: hash_including({}))
        .to_return(status: 200, headers: { "Content-Type" => "application/json" },
                   body: { ok: true, data: { count: rows.size, timelapses: rows } }.to_json)
    end

    def stub_hca_me(identity = {}, status: 200)
      stub_request(:get, "#{Rails.application.config.hack_club_auth.base_url}/api/v1/me")
        .to_return(status: status, body: { identity: identity }.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    teardown do
      OmniAuth.config.mock_auth.clear
    end

    def create_user(admin: false, **attrs)
      User.create!({
        hca_id: "ident!#{SecureRandom.hex(6)}",
        email: "maker-#{SecureRandom.hex(3)}@example.com",
        name: "Maker",
        role: admin ? :admin : :participant,
        onboarding_step: :done,
        ysws_eligible: true,
        tour_seen_at: Time.current,
        devlog_tour_seen_at: Time.current,
        island_tour_seen_at: Time.current
      }.merge(attrs))
    end

    def create_newcomer(**attrs)
      create_user(onboarding_step: :character, tour_seen_at: nil, **attrs)
    end

    def create_reviewer(**attrs) = create_user(role: :reviewer, **attrs)

    def create_tutorial_project(user, finished: true)
      project = user.projects.new(Project::TUTORIAL_FIELDS.merge(tutorial: true))
      project.attach_tutorial_screenshot
      project.save!
      project.finish_tutorial!(actor: user) if finished
      project
    end

    def create_tutorial_reward
      item = ShopItem.create!(name: "Tutorial stickers", kind: :fun, tutorial_reward: true)
      ShopItemRegion::LABELS.each_key { |region| item.shop_item_regions.create!(region: region, hours: 0) }
      item
    end

    def create_veteran(**attrs)
      user = create_user(**attrs)
      LedgerEntry.grant!(user: user, kind: :shipped)
      LedgerEntry.grant!(user: user, kind: :approved, coins: ShopItem.coins_for_hours(10))
      user
    end

    def create_shipped_project(user: nil, actor: nil, **attrs)
      project = create_project(user: user, **attrs)
      project.ship!(actor: actor || project.user)
      # A ship with named links is left unfetched so tests can fetch it themselves.
      attrs.key?(:hackatime_names) ? project.reload : record_ship_hours(project, seconds: 0)
    end

    # Ships if needed, approves the pending devlogs and the round, and so pays it out; campaign steps count from here.
    def release_project(project, reviewer: create_reviewer)
      project.ship!(actor: project.user) unless project.submitted?
      record_ship_hours(project.reload, seconds: 0)
      project.devlogs.pending.each { it.approve!(reviewer: reviewer) }
      project.approve!(reviewer: reviewer, message: "Nice.", justification: "Checked.",
                       hours: project.next_hour_review(reviewer: reviewer))
      project.reload
    end

    def create_released_project(user: nil, **attrs) = release_project(create_shipped_project(user: user, **attrs))

    # Fills the current ship's snapshot as a fetch would, one row per linked name.
    def record_ship_hours(project, seconds:, ai_seconds: 0, art_seconds: 0, lapse_seconds: 0, art_overlap_seconds: 0,
                          art_languages: {}, names: nil)
      snapshot = project.current_ship_snapshot
      names ||= snapshot.link_names.presence || [ "thing" ]
      figures = { "seconds" => seconds, "ai_seconds" => ai_seconds, "art_seconds" => art_seconds,
                  "lapse_seconds" => lapse_seconds, "art_overlap_seconds" => art_overlap_seconds }
      rows = names.each_with_index.map do |name, i|
        { "name" => name }.merge(figures.transform_values { |value| i.zero? ? value : 0 },
                                 "art_languages" => i.zero? ? art_languages : {})
      end
      snapshot.record_fetch!(rows)
      project.reload
    end

    def create_devlog(project, body: "Wired the ledger up to the coins page and fixed the streak count.",
                      **attrs)
      link = project.hackatime_links.first ||
             project.hackatime_links.create!(hackatime_project_name: "thing")
      wanted = Devlog::SECONDS_PER_COIN * Devlog::MAX_COINS * (project.devlogs.count + 1)
      link.update!(counted_seconds: [ link.counted_seconds, wanted ].max)
      project.reload
      project.user.reload
      Devlog.create!(project: project, body: body, **attrs)
    end

    def create_project(user: nil, hackatime_names: [ "thing-#{SecureRandom.hex(3)}" ], checks_passed: true, **attrs)
      project = Project.new({ title: "A Thing", description: "It does things.",
                              repo_url: "https://github.com/maker/a-thing",
                              demo_url: "https://a-thing.example",
                              project_type: :software, platforms: %w[web] }.merge(attrs))
      project.user = user || create_user
      project.screenshot.attach(screenshot_upload)
      hackatime_names.each_with_index do |name, index|
        project.hackatime_links.build(hackatime_project_name: name,
                                      counted_seconds: index.zero? ? Project::MIN_SHIP_HOURS * 3600 : 0)
      end
      project.bypass_submission_lock = true
      project.save!
      record_check_run(project) if checks_passed
      project
    end

    def record_check_run(project, results: [])
      project.check_runs.create!(repo_url: project.repo_url, demo_url: project.demo_url, status: :done,
                                 results: results.map(&:to_h), started_at: Time.current, finished_at: Time.current)
    end

    # Twice, because perform_enqueued_jobs doesn't run the ReviewerCheckJob that ProjectCheckJob queues.
    def perform_project_checks = 2.times { perform_enqueued_jobs }

    def github_url(path) = "#{Rails.application.config.github.base_url}#{path}"

    def stub_github_json(path, body, status: 200, query: hash_including({}), headers: {})
      stub_request(:get, github_url(path)).with(query: query)
        .to_return(status: status, body: body.to_json,
                   headers: { "Content-Type" => "application/json" }.merge(headers))
    end

    # A public repo with the given README and files; readme: nil answers 404.
    # contributors: login => [commits, additions, deletions]; the owner alone by default.
    # files: path => text served from raw.githubusercontent.com (added to paths); other raw paths answer 404.
    # history: [message, committer_login] rows for the commit list; commits_since: false answers no commits.
    def stub_github_repo(full_name, readme:, paths:, releases: [], commits: 12, fork: false, contributors: nil,
                         files: {}, history: nil, commits_since: true, id: nil)
      owner = full_name.split("/").first
      paths = (paths + files.keys).uniq
      contributors ||= { owner => [ commits, 500, 20 ] }
      raw_base = "#{Rails.application.config.github.raw_url}/#{full_name}/abc1234def/"
      stub_request(:get, /\A#{Regexp.escape(raw_base)}/).to_return(status: 404, body: "404: Not Found")
      files.each do |path, text|
        stub_request(:get, "#{raw_base}#{path}").to_return(status: 200, body: text, headers: { "Content-Type" => "text/plain" })
      end
      stub_github_json("/repos/#{full_name}/stats/contributors",
                       contributors.map { |login, (count, added, deleted)|
                         { "author" => { "login" => login }, "total" => count,
                           "weeks" => [ { "w" => 0, "a" => added, "d" => deleted, "c" => count } ] }
                       })
      stub_github_json("/repos/#{full_name}",
                       { "id" => id, "full_name" => full_name, "size" => 42, "default_branch" => "main", "fork" => fork,
                         "parent" => (fork ? { "full_name" => "someone/original",
                                               "html_url" => "https://github.com/someone/original" } : nil) })
      if readme
        stub_request(:get, github_url("/repos/#{full_name}/readme"))
          .to_return { |req| { status: 200, body: readme, headers: { "Content-Type" => "#{req.headers['Accept']}; charset=utf-8" } } }
      else
        stub_github_json("/repos/#{full_name}/readme", { "message" => "Not Found" }, status: 404)
      end
      stub_github_json("/repos/#{full_name}/git/trees/main",
                       { "tree" => paths.map { |p| { "path" => p, "type" => "blob" } }, "truncated" => false })
      stub_github_json("/repos/#{full_name}/releases", releases)
      commit = { "sha" => "abc1234def", "commit" => { "committer" => { "date" => "2026-09-01T12:00:00Z" } } }
      stub_github_json("/repos/#{full_name}/commits", [ commit ],
                       headers: { "Link" => "<#{github_url("/repos/#{full_name}/commits")}?per_page=1&page=#{commits}>; rel=\"last\"" })
      if history
        rows = history.map.with_index do |(message, committer), i|
          { "sha" => "c#{i}", "commit" => { "message" => message }, "author" => { "login" => owner },
            "committer" => { "login" => committer }, "parents" => [ { "sha" => "p#{i}" } ] }
        end
        stub_github_json("/repos/#{full_name}/commits", rows, query: hash_including("per_page" => "100"))
      end
      stub_request(:get, github_url("/repos/#{full_name}/commits"))
        .with(query: hash_including({})) { |req| req.uri.query_values.to_h.key?("since") }
        .to_return(status: 200, body: (commits_since ? [ commit ] : []).to_json, headers: { "Content-Type" => "application/json" })
    end

    def stub_page(url, status: 200, body: "<html>ok</html>", headers: {})
      stub_request(:get, url).to_return(status: status, body: body,
                                        headers: { "Content-Type" => "text/html" }.merge(headers))
    end

    def screenshot_upload(filename: "screenshot.png", type: "image/png", as: nil)
      Rack::Test::UploadedFile.new(file_fixture(filename), type, original_filename: as)
    end

    def create_published_campaign(region_id: 1, title: "The Kiverian Road", **attrs)
      campaign = Campaign.create!({ region_id: region_id, title: title,
                                    description: "A road with steps.",
                                    badge_name: "Roadwalker", badge_glyph: "⚑",
                                    gem_reward: 2 }.merge(attrs))
      campaign.steps.create!(position: 1, kind: :ship_project, descriptor: "Ship a project")
      campaign.steps.create!(position: 2, kind: :ship_project, descriptor: "Ship another")
      item = ShopItem.create!(name: "Road patch", status: :hidden)
      item.image.attach(screenshot_upload)
      item.save!
      campaign.update!(reward_item: item)
      campaign.publish!
      campaign
    end

    def connected_user(**attrs)
      create_user(
        hackatime_user_id: SecureRandom.random_number(1_000..999_999).to_s,
        hackatime_access_token: "tok_#{SecureRandom.hex(4)}",
        hackatime_token_expires_at: 1.hour.from_now,
        address_line_1: "1 Crossroads Way",
        **attrs
      )
    end

    def create_circuit(*users, name: "The Night Shift")
      circuit = Circuit.create!(name: name)
      users.each { |user| circuit.memberships.create!(user: user, joined_at: Time.current) }
      circuit
    end

    def hackatime_url(path) = "#{Rails.application.config.hackatime.base_url}#{path}"

    def stub_hackatime_projects(projects, query: hash_including({}))
      stub_request(:get, hackatime_url("/api/v1/authenticated/projects"))
        .with(query: query)
        .to_return(status: 200, body: { projects: projects }.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    def stub_hackatime_hours(total_seconds, query: hash_including({}))
      stub_request(:get, hackatime_url("/api/v1/authenticated/hours"))
        .with(query: query)
        .to_return(status: 200, body: { total_seconds: total_seconds }.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    # The devlog payout frame refreshes Hackatime on each project page load, so seeded hours need a matching stub.
    def stub_hackatime_for(project)
      links = project.hackatime_links.to_a
      stub_hackatime_projects(links.map { |link| { name: link.hackatime_project_name, total_seconds: link.counted_seconds.to_i } })
      stub_hackatime_hours(links.sum { |link| link.counted_seconds.to_i })
    end

    def stub_hackatime_ai_seconds(seconds, account: nil)
      path = %r{/api/v1/users/#{account || '[^/]+'}/stats}

      stub_request(:get, %r{\A#{Regexp.escape(Rails.application.config.hackatime.base_url)}#{path}})
        .with(query: hash_including({}))
        .to_return(status: 200, body: { total_seconds: seconds }.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    def slack_url(method) = "#{Rails.application.config.slack.base_url}/#{method}"

    # Slack answers 200 with `ok: false` on failure, so status defaults to 200 even for a refusal.
    def stub_slack(method, body = nil, status: 200, headers: {}, **envelope)
      stub_request(:any, slack_url(method))
        .with(query: hash_including({}))
        .to_return(status: status, body: (body || envelope).to_json,
                   headers: { "Content-Type" => "application/json" }.merge(headers))
    end

    def airtable_url(path) = "#{Rails.application.config.airtable.base_url}#{path}"

    def airtable_records_url(table = "Users")
      airtable_url("/v0/#{Rails.application.config.airtable.base_id}/#{table}")
    end

    def stub_airtable(url, body = {}, status: 200, headers: {})
      stub_request(:any, url)
        .to_return(status: status, body: body.to_json,
                   headers: { "Content-Type" => "application/json" }.merge(headers))
    end

    def fraud_url(path) = "#{Rails.application.config.fraud.base_url}#{path}"

    def fraud_projects_url = fraud_url(Fraud::Client::PROJECTS_PATH)

    def stub_fraud_create(body = { "id" => "joe-1", "status" => "pending" }, status: 201)
      stub_request(:post, fraud_projects_url)
        .to_return(status: status, body: body.to_json,
                   headers: { "Content-Type" => "application/json" })
    end

    def with_fraud(api_key: "ysws_test", webhook_token: nil, webhook_secret: nil, webhook_disabled: false)
      config = Rails.application.config.fraud
      was = [ config.api_key, config.webhook_token, config.webhook_secret, config.webhook_disabled ]
      config.api_key = api_key
      config.webhook_token = webhook_token
      config.webhook_secret = webhook_secret
      config.webhook_disabled = webhook_disabled
      yield
    ensure
      config.api_key, config.webhook_token, config.webhook_secret, config.webhook_disabled = was
    end

    def with_airtable(pat: "pat-test", base_id: "appTest")
      was = [ Rails.application.config.airtable.pat, Rails.application.config.airtable.base_id ]
      Rails.application.config.airtable.pat = pat
      Rails.application.config.airtable.base_id = base_id
      yield
    ensure
      Rails.application.config.airtable.pat, Rails.application.config.airtable.base_id = was
    end

    def with_slack_token(token = "xoxb-test")
      was = Rails.application.config.slack.token
      Rails.application.config.slack.token = token
      yield
    ensure
      Rails.application.config.slack.token = was
    end
  end
end

module ActionDispatch
  class IntegrationTest
    # The test body keeps its own Current across requests, so a settings change made inside a request
    # would stay hidden behind the row cached before it.
    %i[get post patch put delete].each do |verb|
      define_method(verb) do |*args, **options|
        super(*args, **options).tap { Current.settings = nil }
      end
    end

    def sign_in_as(user, **claims)
      OmniAuth.config.mock_auth[:hack_club] = hack_club_auth_hash(
        uid: user.hca_id, email: user.email, name: user.name, **claims
      )
      get "/auth/hack_club/callback"
      follow_redirect! if response.redirect?
      user
    end

    def hack_club_auth_hash(uid:, email: nil, name: nil, **raw)
      OmniAuth::AuthHash.new(
        provider: "hack_club",
        uid: uid,
        info: { email: email, name: name },
        credentials: { token: "id_token" },
        extra: { raw_info: { "email" => email, "name" => name }.merge(raw.stringify_keys) }
      )
    end

    def lapse_auth_hash(uid: "lp_9", token: "lp_token", expires_at: 30.days.from_now.to_i, **info)
      OmniAuth::AuthHash.new(
        provider: "lapse",
        uid: uid,
        info: { handle: "cornifer", name: "Cornifer" }.merge(info),
        credentials: { token: token, expires_at: expires_at },
        extra: { raw_info: { "id" => uid } }
      )
    end

    def hackatime_auth_hash(uid: "42", token: "ht_token", expires_at: 1.hour.from_now.to_i, **info)
      OmniAuth::AuthHash.new(
        provider: "hackatime",
        uid: uid,
        info: { email: "maker@example.com" }.merge(info),
        credentials: { token: token, expires_at: expires_at },
        extra: { raw_info: { "id" => uid } }
      )
    end
  end
end
