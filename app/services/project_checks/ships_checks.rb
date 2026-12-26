# frozen_string_literal: true

module ProjectChecks
  # Reviewer-only. Lists approved ships of the same repository in other programs.
  class ShipsChecks < Check
    check :shipped_elsewhere, :info

    OWN_PROGRAM = "voyage"
    MAX_RESOLVED = 15
    THREADS = 5
    # ProjectCheckRun::STALLED_AFTER covers every check in the run, so this one can't use all of it.
    TIME_LIMIT = 30
    SHARED_DEMO_HOSTS = %w[hackclub.com slack.com].freeze

    Match = Data.define(:ship, :reason) do
      def same_repository? = reason != :demo
    end

    REASONS = {
      link: nil,
      inside: "another link inside this repository",
      renamed: "an old link that now leads to this repository",
      demo: "different repository, same demo link"
    }.freeze

    def shipped_elsewhere
      return if ctx.repo_url.blank?
      if Github::Client.github_url?(ctx.repo_url) && RepoLink.github_repo(ctx.repo_url).nil?
        raise Context::Skip, "Skipped because the link isn't a repository."
      end

      @matches = {}
      @errors = []
      @notes = []
      resolve_submitted_link
      @links.each { |link| look_up(link) }
      check_earlier_ships
      result
    end

    private

    def resolve_submitted_link
      final = nil
      repo = RepoLink.github_repo(ctx.repo_url)
      if repo.nil?
        final = attempt { SafeHttp.get(ctx.repo_url, max_bytes: 1.kilobyte).url }
        repo = final && RepoLink.github_repo(final)
      end
      info = repo && attempt { ctx.repo_info_for(repo) }

      @repo_id = info&.dig("id")
      @names = [ repo&.full_name, info&.dig("full_name") ].compact_blank.uniq(&:downcase)
      @links = [ *@names.map { |name| "https://github.com/#{name}" }, ctx.repo_url, final ].compact
                 .uniq { |link| RepoLink.without_scheme(link) }
      @keys = @links.map { |link| RepoLink.key(link) }.uniq
    end

    def look_up(link)
      data = attempt { client.lookup(link) } || return
      Array(data["ships"]).each { |ship| add(ship, :link) }
      Array(data["related"]).each { |ship| add(ship, :inside) }
    end

    # The Ships API doesn't follow renames, so a ship under the repository's old link is only found by listing
    # the person's ships and following each link.
    def check_earlier_ships
      ships = earlier_ships.reject { |ship| own?(ship) || @matches.key?(ship["id"]) }
      ships.each { |ship| add(ship, :link) if @keys.include?(RepoLink.key(ship["code_url"])) }

      unresolved = ships.reject { |ship| @matches.key?(ship["id"]) || ship["code_url"].blank? }
      resolved = follow_links(unresolved)
      if resolved < unresolved.size
        @notes << "Only #{resolved} of this member's #{unresolved.size} other ships were checked for renamed repositories."
      end

      demo = demo_key(ctx.demo_url)
      ships.each { |ship| add(ship, :demo) if demo && demo_key(ship["demo_url"]) == demo }
    end

    def earlier_ships
      owners = @names.map { |name| name.split("/").first.downcase }.uniq
      slack_id = project.user.slack_id
      lists = []
      lists << attempt { client.list(github_username: owners.join(",")) } if owners.any?
      lists << attempt { client.list(slack_id: slack_id) } if slack_id.present?
      lists.compact!
      @notes << "Only this member's newest #{Ships::Client::PAGE_SIZE} ships were checked." if lists.any?(&:truncated)
      lists.flat_map(&:ships).uniq { |ship| ship["id"] }
    end

    # The number of ships whose link was followed.
    def follow_links(ships)
      deadline = now + TIME_LIMIT
      queue = ships.first(MAX_RESOLVED)
      threads = queue.each_slice((queue.size / THREADS.to_f).ceil.clamp(1, MAX_RESOLVED)).map do |slice|
        Thread.new do
          Rails.application.executor.wrap do
            slice.take_while { now < deadline }.map { |ship| [ ship, attempt { leads_here?(ship["code_url"]) } ] }
          end
        end
      end
      followed = ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.flat_map(&:value) }
      followed.each { |ship, here| add(ship, :renamed) if here }
      followed.size
    end

    def leads_here?(url)
      repo = RepoLink.github_repo(url)
      if repo.nil?
        final = redirect_target(url) || return
        return true if @keys.include?(RepoLink.key(final))

        repo = RepoLink.github_repo(final)
      end
      return false if repo.nil? || @names.empty?

      info = ctx.repo_info_for(repo) || return
      (@repo_id && info["id"] == @repo_id) || @names.any? { |name| name.casecmp?(info["full_name"].to_s) }
    end

    # An old ship's dead link shouldn't turn every later run of this check into an error.
    def redirect_target(url)
      SafeHttp.get(RepoLink.absolute(url), max_bytes: 1.kilobyte).url
    rescue SafeHttp::Error
      @notes << "Couldn't open #{url.to_s.truncate(100)} from an earlier ship."
      nil
    end

    def result
      matches = @matches.values.sort_by { |match| match.same_repository? ? 0 : 1 }
      if matches.empty?
        raise @errors.first if @errors.any?

        return pass(:shipped_elsewhere, [ "No approved ship in another program uses this repository.", *@notes ].join(" "))
      end

      @notes << "Some lookups couldn't finish. There may be more matches." if @errors.any?
      failure(:shipped_elsewhere, [ summary(matches), *@notes ].join(" "), evidence: matches.map { |match| describe(match) })
    end

    def summary(matches)
      same = matches.select(&:same_repository?)
      if same.empty?
        return "No approved ship in another program uses this repository. " \
               "#{programs(matches).upcase_first} approved one with the same demo link."
      end

      "Already approved by #{programs(same)}. Check that these hours weren't counted there."
    end

    def programs(matches) = matches.map { |match| program_name(match.ship) }.uniq.to_sentence

    def program_name(ship) = ship.dig("program", "name").presence || "an unnamed program"

    def describe(match)
      ship = match.ship
      hours = ship["hours"]
      approved = ship["approved_at"].to_s[/\A\d{4}-\d{2}-\d{2}/]
      [ "#{program_name(ship)}: #{hours ? "#{hours} hours" : 'hours unknown'}", ("approved #{approved}" if approved),
        ship["code_url"].to_s.strip.presence&.truncate(200), REASONS.fetch(match.reason) ].compact.join(", ")
    end

    def add(ship, reason)
      @matches[ship["id"]] ||= Match.new(ship: ship, reason: reason) unless own?(ship)
    end

    def own?(ship) = ship.dig("program", "id") == OWN_PROGRAM

    def demo_key(url)
      return if url.blank? || host_matches?(host_of(RepoLink.absolute(url)), SHARED_DEMO_HOSTS)

      RepoLink.without_scheme(url)
    end

    # One failed request doesn't hide what the others found; result reports it.
    def attempt
      yield
    rescue Ships::Client::Error, Github::Client::Error, SafeHttp::Error => e
      @errors << e
      nil
    end

    def client = @client ||= Ships::Client.new

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
