# frozen_string_literal: true

module ProjectChecks
  # Every check is plain Ruby over data read from GitHub and the demo URL; nothing from the repository is
  # executed or interpreted, so README text can't change a result except through the rules written here.
  class Runner
    GROUPS = [ RepoChecks, ReadmeChecks, DemoChecks, ReleaseChecks, HardwareChecks, StructureChecks, CommitChecks,
               HistoryChecks, ShipsChecks ].freeze

    def initialize(project:, repo_url:, demo_url:, github: Github::Client.new)
      @ctx = Context.new(project: project, repo_url: repo_url, demo_url: demo_url, github: github)
    end

    def call(reviewer_only: false)
      GROUPS.flat_map do |group|
        instance = group.new(@ctx)
        group.registry.filter_map do |key, severity|
          run(instance, key, severity) if (severity == "info") == reviewer_only
        end
      end
    end

    def commit_sha
      @ctx.github? && @ctx.repo_info ? @ctx.commits.latest_sha : nil
    rescue Github::Client::Error, Context::Skip
      nil
    end

    private

    def run(instance, key, severity)
      instance.public_send(key)
    rescue Context::Skip => e
      Result.skipped(key, severity, e.message)
    rescue Github::Client::Error, Youtube::Client::Error, Ships::Client::Error, SafeHttp::Error => e
      Result.error(key, severity, "Couldn't run this check (#{e.message}). A reviewer will look at it.")
    rescue StandardError => e
      Sentry.capture_exception(e, extra: { project_id: @ctx.project.id, check: key })
      Result.error(key, severity, "Couldn't run this check. A reviewer will look at it.")
    end
  end
end
