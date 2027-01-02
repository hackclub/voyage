# frozen_string_literal: true

module Github
  # Read-only, public repositories only. Nothing here downloads release assets or archives.
  class Client
    include HttpJsonClient
    class Error < StandardError; end

    README_MAX_BYTES = 512.kilobytes

    Repo = Data.define(:owner, :name, :subdir) do
      def full_name = "#{owner}/#{name}"
    end

    HOSTS = %w[github.com www.github.com].freeze
    RESERVED_OWNERS = %w[orgs settings marketplace topics collections sponsors apps features].freeze
    OWNER_FORMAT = /\A[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?\z/
    NAME_FORMAT = /\A(?!\.\.?(?:\.git)?\z)[A-Za-z0-9._-]+\z/

    # github.com/owner/repo, optionally .git, /tree/<ref>/<subdir> or /blob/... Anything else is nil.
    def self.parse_repo_url(url)
      uri = URI.parse(url.to_s.strip)
      return unless uri.is_a?(URI::HTTP) && HOSTS.include?(uri.host&.downcase)

      owner, name, kind, _ref, *rest = uri.path.to_s.split("/").reject(&:blank?)
      return if owner.blank? || name.blank? || RESERVED_OWNERS.include?(owner.downcase)
      # Dot segments would be resolved by the HTTP client and send the token to another API path.
      return unless owner.match?(OWNER_FORMAT) && name.match?(NAME_FORMAT)
      return if rest.any? { |part| part.in?(%w[. ..]) }

      subdir = kind == "tree" && rest.any? ? rest.join("/") : nil
      Repo.new(owner: owner, name: name.delete_suffix(".git"), subdir: subdir)
    rescue URI::InvalidURIError
      nil
    end

    def self.github_url?(url)
      uri = URI.parse(url.to_s.strip)
      uri.is_a?(URI::HTTP) && HOSTS.include?(uri.host&.downcase)
    rescue URI::InvalidURIError
      false
    end

    def initialize(token: Rails.application.config.github.token, base_url: Rails.application.config.github.base_url)
      @token = token
      @base_url = base_url
    end

    # nil when GitHub says 404, which is also its answer for a private repo the token can't see.
    # A private repo the token can see is also nil, so its files never show up in a member's check results.
    # A renamed or transferred repo answers 301 to /repositories/<id>; the body returned is the new one,
    # so its full_name differs from repo.full_name.
    def repo(repo)
      response = request("/repos/#{repo.full_name}")
      if response.status == 301
        id = (response.headers["location"] || response.body.try(:[], "url")).to_s[%r{/repositories/(\d+)\z}, 1]
        raise Error, "GitHub answered 301" unless id

        response = request("/repositories/#{id}")
      end
      return if response.status == 404

      raise_unless_ok(response)
      body = response.body
      body.is_a?(Hash) && body["private"] == true ? nil : body
    end

    def readme(repo)
      subdir = repo.subdir&.split("/")&.map { |part| ERB::Util.url_encode(part) }&.join("/")
      path = [ "/repos/#{repo.full_name}/readme", subdir ].compact.join("/")
      # Not raw+json: GitHub echoes it as the Content-Type, and the JSON middleware then parses the markdown.
      response = request(path, accept: "application/vnd.github.raw")
      return if response.status == 404

      raise_unless_ok(response)
      response.body.to_s.byteslice(0, README_MAX_BYTES).to_s.scrub
    end

    # sizes maps a path to its size in bytes, when GitHub gave one.
    # empty is for the whole repository, not repo.subdir. GitHub answers 409 for a repository with no commits;
    # the size field of /repos/{owner}/{repo} can be 0 for a repository that has files.
    Tree = Data.define(:paths, :truncated, :sizes, :empty)

    def tree(repo, ref)
      response = request("/repos/#{repo.full_name}/git/trees/#{ERB::Util.url_encode(ref)}", params: { recursive: 1 })
      if response.status.in?([ 404, 409 ])
        return Tree.new(paths: [], truncated: false, sizes: {}, empty: response.status == 409)
      end

      raise_unless_ok(response)
      body = response.body
      truncated = body["truncated"] == true
      empty = Array(body["tree"]).empty? && !truncated
      rows = Array(body["tree"]).select { |row| row["type"] == "blob" }
      sizes = rows.to_h { |row| [ row["path"].to_s, row["size"]&.to_i ] }
      if repo.subdir
        sizes = sizes.filter_map { |p, size| [ p.delete_prefix("#{repo.subdir}/"), size ] if p.start_with?("#{repo.subdir}/") }.to_h
      end
      Tree.new(paths: sizes.keys, truncated: truncated, sizes: sizes.compact, empty: empty)
    end

    RAW_MAX_BYTES = 200.kilobytes

    # From raw.githubusercontent.com, which doesn't count against the API rate limit. nil when missing.
    def raw_file(repo, ref, path)
      full_path = [ repo.subdir, path ].compact.join("/").split("/").map { |part| ERB::Util.url_encode(part) }.join("/")
      response = raw_connection.get("/#{repo.owner}/#{repo.name}/#{ERB::Util.url_encode(ref)}/#{full_path}")
      return if response.status == 404

      raise_unless_ok(response)
      response.body.to_s.byteslice(0, RAW_MAX_BYTES).to_s.scrub
    rescue Faraday::Error => e
      raise Error, "GitHub request failed: #{e.message}"
    end

    CommitRow = Data.define(:sha, :message, :author_login, :committer_login, :merge)

    def commit_list(repo, pages: 3)
      (1..pages).each_with_object([]) do |page, rows|
        batch = Array(get_json("/repos/#{repo.full_name}/commits", { per_page: 100, page: page, path: repo.subdir }.compact))
        rows.concat(batch.map do |row|
          CommitRow.new(sha: row["sha"].to_s, message: row.dig("commit", "message").to_s.lines.first.to_s.strip,
                        author_login: row.dig("author", "login").to_s, committer_login: row.dig("committer", "login").to_s,
                        merge: Array(row["parents"]).size > 1)
        end)
        break rows if batch.size < 100
      end
    end

    CommitStats = Data.define(:sha, :url, :message, :author, :authored_at, :additions, :deletions, :merge)
    CommitHistory = Data.define(:commits, :truncated)

    HISTORY_QUERY = <<~GRAPHQL
      query($owner: String!, $name: String!, $since: GitTimestamp, $until: GitTimestamp, $path: String, $after: String) {
        repository(owner: $owner, name: $name) {
          isPrivate
          defaultBranchRef { target { ... on Commit {
            history(first: 100, after: $after, since: $since, until: $until, path: $path) {
              pageInfo { hasNextPage endCursor }
              nodes { oid url messageHeadline authoredDate additions deletions parents { totalCount } author { name user { login } } }
            }
          } } }
        }
      }
    GRAPHQL

    # Default branch only, newest first. REST gives line counts for one commit per request; GraphQL gives them for 100.
    # nil for a missing repo and for a private one, like #repo.
    def commit_history(repo, since:, until_time:, pages: 3)
      raise Error, "no GitHub token" if @token.blank?

      variables = { owner: repo.owner, name: repo.name, path: repo.subdir, since: since.utc.iso8601, until: until_time.utc.iso8601 }
      commits = []
      pages.times do
        found = graphql(HISTORY_QUERY, variables)["repository"]
        return if found.nil? || found["isPrivate"]

        history = found.dig("defaultBranchRef", "target", "history") || {}
        commits.concat(Array(history["nodes"]).map { |node| commit_stats(node) })
        return CommitHistory.new(commits: commits, truncated: false) unless history.dig("pageInfo", "hasNextPage")

        variables[:after] = history.dig("pageInfo", "endCursor")
      end
      CommitHistory.new(commits: commits, truncated: true)
    end

    def commits_since?(repo, time)
      body = get_json("/repos/#{repo.full_name}/commits", { per_page: 1, since: time.utc.iso8601, path: repo.subdir }.compact)
      Array(body).any?
    end

    def releases(repo) = Array(get_json("/repos/#{repo.full_name}/releases", per_page: 10))

    Commits = Data.define(:count, :latest_sha, :latest_at, :first_at)

    # Two requests: the Link header's last page at per_page=1 is the commit count, and that page is the first commit.
    def commits(repo)
      response = request("/repos/#{repo.full_name}/commits", params: { per_page: 1 })
      return Commits.new(count: 0, latest_sha: nil, latest_at: nil, first_at: nil) if response.status.in?([ 404, 409 ])

      raise_unless_ok(response)
      latest = Array(response.body).first || {}
      last_page = response.headers["link"].to_s[/[?&]page=(\d+)>; rel="last"/, 1]&.to_i
      count = last_page || Array(response.body).size

      first = latest
      if last_page && last_page > 1
        first_response = request("/repos/#{repo.full_name}/commits", params: { per_page: 1, page: last_page })
        raise_unless_ok(first_response)
        first = Array(first_response.body).first || latest
      end

      Commits.new(count: count, latest_sha: latest["sha"],
                  latest_at: commit_time(latest), first_at: commit_time(first))
    end

    Contributor = Data.define(:login, :commits, :additions, :deletions)
    STATS_ATTEMPTS = 3

    # Default branch only. GitHub answers 202 while it builds the stats; after STATS_ATTEMPTS the plain
    # contributors list is used, which has commit counts but no line counts (additions and deletions are nil).
    def contributors(repo)
      STATS_ATTEMPTS.times do |attempt|
        response = request("/repos/#{repo.full_name}/stats/contributors")
        return [] if response.status.in?([ 204, 404 ])
        return contributor_stats(response.body) if response.status == 200 && response.body.is_a?(Array)

        raise_unless_ok(response) unless response.status == 202
        sleep(retry_delay * (attempt + 1))
      end

      Array(get_json("/repos/#{repo.full_name}/contributors", per_page: 100)).map do |row|
        Contributor.new(login: row["login"].to_s, commits: row["contributions"].to_i, additions: nil, deletions: nil)
      end
    end

    private

    def retry_delay = Rails.env.test? ? 0 : 1

    def contributor_stats(rows)
      rows.map do |row|
        weeks = Array(row["weeks"])
        Contributor.new(login: row.dig("author", "login").to_s, commits: row["total"].to_i,
                        additions: weeks.sum { |w| w["a"].to_i }, deletions: weeks.sum { |w| w["d"].to_i })
      end
    end

    # GraphQL answers 200 for most errors. A missing repository is the only one that isn't a failure.
    def graphql(query, variables)
      response = connection.post("/graphql", { query: query, variables: variables.compact })
      raise_unless_ok(response)
      body = response.body
      raise Error, "GitHub answered without JSON" unless body.is_a?(Hash)

      error = Array(body["errors"]).find { |row| row["type"] != "NOT_FOUND" }
      raise Error, "GitHub answered: #{error['message']}" if error

      body["data"] || {}
    rescue Faraday::Error => e
      raise Error, "GitHub request failed: #{e.message}"
    end

    def commit_stats(node)
      author = node["author"] || {}
      CommitStats.new(sha: node["oid"], url: node["url"], message: node["messageHeadline"].to_s,
                      author: author.dig("user", "login") || author["name"].to_s,
                      authored_at: Time.zone.parse(node["authoredDate"]),
                      additions: node["additions"].to_i, deletions: node["deletions"].to_i,
                      merge: node.dig("parents", "totalCount").to_i > 1)
    end

    def commit_time(row)
      value = row.dig("commit", "committer", "date") || row.dig("commit", "author", "date")
      value && Time.zone.parse(value)
    end

    def get_json(path, params = {})
      response = request(path, params: params)
      return if response.status == 404

      raise_unless_ok(response)
      response.body
    end

    def request(path, params: {}, accept: "application/vnd.github+json")
      connection.get(path, params) do |req|
        req.headers["Accept"] = accept
        req.headers["X-GitHub-Api-Version"] = "2022-11-28"
      end
    rescue Faraday::Error => e
      raise Error, "GitHub request failed: #{e.message}"
    end

    def raise_unless_ok(response)
      return if response.success?

      if response.status.in?([ 403, 429 ]) && response.headers["x-ratelimit-remaining"] == "0"
        raise Error, "GitHub rate limit reached"
      end
      raise Error, "GitHub answered #{response.status}"
    end

    def raw_connection
      @raw_connection ||= Faraday.new(url: Rails.application.config.github.raw_url, request: { timeout: 10, open_timeout: 5 },
                                      headers: { "User-Agent" => SafeHttp::USER_AGENT }) do |f|
        f.adapter :net_http_persistent
      end
    end

    def connection
      @connection ||= build_json_connection(url: @base_url, token: @token, keep_alive: true).tap do |f|
        f.headers.delete("Authorization") if @token.blank?
        f.headers["User-Agent"] = SafeHttp::USER_AGENT
      end
    end
  end
end
