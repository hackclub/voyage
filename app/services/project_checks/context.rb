# frozen_string_literal: true

module ProjectChecks
  # What the checks read, fetched once and lazily. Raises Skip when a check depends on a repo that isn't there.
  class Context
    class Skip < StandardError; end

    attr_reader :project, :repo_url, :demo_url

    def initialize(project:, repo_url:, demo_url:, github: Github::Client.new)
      @project = project
      @repo_url = repo_url.to_s
      @demo_url = demo_url.to_s
      @github = github
    end

    def github_repo = @github_repo ||= Github::Client.parse_repo_url(repo_url)

    def github? = github_repo.present?

    def repo_info
      return @repo_info if defined?(@repo_info)

      @repo_info = github? ? repo_info_for(github_repo) : nil
    end

    def repo_info_for(repo)
      @repo_infos ||= {}
      @repo_infos.fetch(repo.full_name.downcase) { |name| @repo_infos[name] = @github.repo(repo) }
    end

    def repo!
      raise Skip, "Skipped because the repository couldn't be read." if found_repo!.nil?
      raise Skip, "Skipped until the repository link is updated." if moved_to
      raise Skip, "Skipped because the repository couldn't be read." if repo_empty?

      repo_info
    end

    # The repository's current owner/name when the link uses an old one. GitHub matches names case-insensitively.
    def moved_to
      name = repo_info&.dig("full_name").to_s
      name if name.present? && !name.casecmp?(github_repo.full_name)
    end

    # false when the tree request fails, so a rate limit or network error is never reported as an empty repository.
    def repo_empty?
      return @repo_empty if defined?(@repo_empty)

      @repo_empty = found_repo!.present? && load_tree.empty
    rescue Github::Client::Error
      @repo_empty = false
    end

    def readme
      return @readme if defined?(@readme)

      repo!
      @readme = @github.readme(github_repo)
    end

    def readme!
      readme.presence || raise(Skip, "Skipped because there's no README.")
    end

    def tree = repo! && load_tree

    def releases = @releases ||= repo! && @github.releases(github_repo)

    def commits = @commits ||= repo! && @github.commits(github_repo)

    def contributors = @contributors ||= repo! && @github.contributors(github_repo)

    def commit_list = @commit_list ||= repo! && @github.commit_list(github_repo)

    def commits_since?(time) = repo! && @github.commits_since?(github_repo, time)

    MAX_FILES = 40
    FILE_THREADS = 5

    # path => text for the given paths (up to MAX_FILES, small files only). Missing files are left out.
    def files(wanted)
      @files ||= {}
      fetch = wanted.reject { |path| @files.key?(path) || tree.sizes[path].to_i > Github::Client::RAW_MAX_BYTES }
                    .first([ MAX_FILES - @files.size, 0 ].max)
      ref = commits.latest_sha || repo!["default_branch"]
      threads = fetch.each_slice((fetch.size / FILE_THREADS.to_f).ceil.clamp(1, MAX_FILES)).map do |slice|
        Thread.new { Rails.application.executor.wrap { slice.to_h { |path| [ path, @github.raw_file(github_repo, ref, path) ] } } }
      end
      ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.each { |t| @files.merge!(t.value) } }
      @files.slice(*wanted).compact
    end

    def demo_response
      return @demo_response if defined?(@demo_response)

      @demo_error = nil
      @demo_response = SafeHttp.get(demo_url, max_bytes: 256.kilobytes)
    rescue SafeHttp::Error => e
      @demo_error = e
      @demo_response = nil
    end

    def demo_error
      demo_response
      @demo_error
    end

    private

    def found_repo!
      raise Skip, "Only GitHub repositories are checked automatically; a reviewer will look at this one." unless github?

      repo_info
    end

    def load_tree
      @tree ||= @github.tree(github_repo, repo_info["default_branch"].presence || "HEAD")
    end
  end
end
