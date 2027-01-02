# frozen_string_literal: true

# A ship's Hackatime time and GitHub commits. Each comes back with a problem (a symbol) instead of raising, so one still
# shows when the other fails.
class ShipActivity
  Tracked = Data.define(:spans, :problem)
  Commits = Data.define(:rows, :rest_seconds, :truncated, :problem)
  Row = Data.define(:commit, :seconds)

  def initialize(snapshot)
    @snapshot = snapshot
    @project = snapshot.project
    @user = @project.user
  end

  attr_reader :snapshot

  def zone = @user.time_zone_or_default

  def tracked = @tracked ||= fetch_tracked

  def commits = @commits ||= fetch_commits

  private

  def fetch_tracked
    return untracked(:no_links) if @snapshot.link_names.empty?
    return untracked(:not_connected) if !@user.hackatime_connected? || @user.hackatime_user_id.blank?

    Tracked.new(spans: TrackedSpans.new(span_pairs, within: @snapshot.window), problem: nil)
  # A viewer's page load doesn't disconnect the member. SnapshotFetch does that.
  rescue Hackatime::Client::Unauthorized
    untracked(:hackatime_refused)
  rescue Hackatime::Client::Error => e
    Rails.logger.warn("[hackatime] no spans for ship #{@snapshot.id}: #{e.message}")
    untracked(:hackatime_down)
  end

  def untracked(problem) = Tracked.new(spans: nil, problem: problem)

  def span_pairs
    Rails.cache.fetch([ "ship-spans", @snapshot.id, @snapshot.fetched_at.to_i, @snapshot.link_names ], expires_in: 10.minutes) do
      client = Hackatime::Client.new(@user.hackatime_access_token)
      @snapshot.link_names.flat_map do |name|
        client.spans(@user.hackatime_user_id, project: name, start_date: @snapshot.window_start_at, end_date: @snapshot.window_end_at)
      end
    end
  end

  def fetch_commits
    repo = ProjectChecks::RepoLink.github_repo(@project.repo_url)
    return no_commits(:not_github) unless repo

    history = Github::Client.new.commit_history(repo, since: @snapshot.window_start_at, until_time: @snapshot.window_end_at)
    return no_commits(:repo_missing) unless history

    timed(history)
  rescue Github::Client::Error => e
    Rails.logger.warn("[github] no commits for ship #{@snapshot.id}: #{e.message}")
    no_commits(:github_down)
  end

  def no_commits(problem) = Commits.new(rows: [], rest_seconds: nil, truncated: false, problem: problem)

  def timed(history)
    commits = history.commits.reject(&:merge).sort_by(&:authored_at)
    # The commit before the oldest one is unknown when there are more, so its time can't be counted.
    from = history.truncated && commits.any? ? commits.shift.authored_at : @snapshot.window_start_at
    rows = commits.map do |commit|
      row = Row.new(commit: commit, seconds: seconds_between(from, commit.authored_at))
      from = commit.authored_at
      row
    end
    Commits.new(rows: rows.reverse, rest_seconds: seconds_between(from, @snapshot.window_end_at),
                truncated: history.truncated, problem: nil)
  end

  def seconds_between(from, to) = tracked.spans&.seconds_between(from, to)
end
