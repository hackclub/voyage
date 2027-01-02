# frozen_string_literal: true

module Hackatime
  # The project list reports lifetime totals by default, which is exactly what a YSWS program must not pay out on.
  class Client
    include HttpJsonClient
    class Error < StandardError; end
    class Unauthorized < Error; end

    Project = Data.define(:name, :total_seconds, :languages, :archived) do
      def hours = (total_seconds / 3600.0).round(1)
    end

    # Needs no member token, so it also covers members who disconnected. Nil when Hackatime has no such account.
    def self.public_trust_level(account)
      connection = Faraday.new(url: Rails.application.config.hackatime.base_url,
                               request: { timeout: TIMEOUT, open_timeout: OPEN_TIMEOUT }) do |f|
        f.response :json
        f.response :raise_error
      end
      body = connection.get("/api/v1/users/#{ERB::Util.url_encode(account.to_s)}/trust_factor").body
      body["trust_level"].presence if body.is_a?(Hash)
    rescue Faraday::ResourceNotFound
      nil
    rescue Faraday::Error => e
      raise Error, "Hackatime trust lookup failed: #{e.message}"
    end

    def initialize(access_token, base_url: nil)
      raise Unauthorized, "no Hackatime access token" if access_token.blank?

      @access_token = access_token
      @base_url = base_url || Rails.application.config.hackatime.base_url
    end

    def me
      get("/api/v1/authenticated/me")
    end

    # Hackatime still answers /me for a banned account, while its other endpoints refuse it.
    def trust_level
      body = me
      body.dig("trust_factor", "trust_level").presence if body.is_a?(Hash)
    end

    def projects(start_date: nil, include_archived: false)
      params = { include_archived: include_archived }
      params[:start_date] = start_date.to_date.iso8601 if start_date.present?

      body = get("/api/v1/authenticated/projects", params)
      Array(extract_projects(body)).map do |p|
        p = p.with_indifferent_access
        Project.new(
          name: p[:name].to_s,
          total_seconds: p[:total_seconds].to_i,
          languages: Array(p[:languages]).map(&:to_s),
          archived: ActiveModel::Type::Boolean.new.cast(p[:archived]) || false
        )
      end
    end

    def total_seconds(start_date: nil, end_date: nil)
      params = {}
      params[:start_date] = start_date.to_date.iso8601 if start_date.present?
      params[:end_date] = end_date.to_date.iso8601 if end_date.present?

      get("/api/v1/authenticated/hours", params).with_indifferent_access[:total_seconds].to_i
    end

    def category_seconds(account, categories:, projects: [], start_date: nil)
      raise Error, "no categories to filter by" if Array(categories).empty?

      stats_seconds(account, categories: categories, projects: projects, start_date: start_date)
    end

    # Bounds are inclusive; a Time is sent to the second, a Date as that whole day.
    def stats_seconds(account, projects: [], categories: nil, start_date: nil, end_date: nil)
      raise Error, "no Hackatime account id" if account.blank?

      params = { total_seconds: true }
      params[:filter_by_category] = Array(categories).join(",") if categories.present?
      params[:filter_by_project] = project_filter(projects) if projects.present?
      params[:start_date] = bound(start_date) if start_date.present?
      params[:end_date] = bound(end_date) if end_date.present?

      body = get("/api/v1/users/#{ERB::Util.url_encode(account.to_s)}/stats", params)
      body = body.with_indifferent_access if body.is_a?(Hash)
      total = body.is_a?(Hash) ? (body[:total_seconds] || body.dig(:data, :total_seconds)) : nil

      total&.to_i
    end

    # Seconds per language name. Hackatime ignores `filter_by_category` on this breakdown.
    def language_seconds(account, projects:, start_date: nil, end_date: nil)
      raise Error, "no Hackatime account id" if account.blank?

      params = { features: "languages", filter_by_project: project_filter(projects) }
      params[:start_date] = bound(start_date) if start_date.present?
      params[:end_date] = bound(end_date) if end_date.present?

      body = get("/api/v1/users/#{ERB::Util.url_encode(account.to_s)}/stats", params)
      languages = body.is_a?(Hash) ? body.dig("data", "languages") : nil
      raise Error, "Hackatime answered without a language breakdown" unless languages.is_a?(Array)

      languages.each_with_object(Hash.new(0)) do |row, totals|
        totals[row["name"].to_s] += row["total_seconds"].to_i if row.is_a?(Hash)
      end
    end

    # `consistent` false means the project endpoint likely ignored `start_date`; show as unverified, not hidden.
    def windowed(start_date: nil)
      projects = projects(start_date: start_date)
      account_total = total_seconds(start_date: start_date)
      project_sum = projects.sum(&:total_seconds)

      consistent = start_date.blank? || account_total.zero? ||
                   project_sum <= (account_total * 1.05).ceil

      { projects: projects, account_seconds: account_total,
        project_seconds: project_sum, consistent: consistent }
    end

    private

    def bound(value) = value.respond_to?(:hour) ? value.utc.iso8601 : value.to_date.iso8601

    # Hackatime splits a string filter on commas, but matches each name in a list (`filter_by_project[]`) whole.
    # The list form isn't in its docs, so it is only sent when a name needs it.
    def project_filter(projects)
      names = Array(projects)
      names.any? { |name| name.include?(",") } ? names : names.join(",")
    end

    def extract_projects(body)
      case body
      when Array then body
      when Hash  then body["projects"] || body["data"] || []
      else []
      end
    end

    def get(path, params = {})
      response = connection.get(path, params.compact)
      response.body
    rescue Faraday::UnauthorizedError, Faraday::ForbiddenError => e
      raise Unauthorized, "Hackatime rejected the token (#{e.response&.dig(:status)})"
    rescue Faraday::Error => e
      raise Error, "Hackatime request to #{path} failed: #{e.message}"
    end

    def connection
      @connection ||= build_json_connection(url: @base_url, token: @access_token,
                                            raise_on_status: true)
    end
  end
end
