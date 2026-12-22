require_relative "boot"

require "rails/all"
require_relative "../lib/webhook_token_in_path"
require_relative "../lib/public_file_cache"
require_relative "../lib/stale_asset_fallback"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module V2
  class Application < Rails::Application
    config.load_defaults 8.1

    config.watchable_files << config.root.join("config/help_topics.json")

    # `omniauth` ignored: Zeitwerk would camelize it to `Omniauth`, but the
    # gem's namespace is `OmniAuth`. Required explicitly from
    # config/initializers/omniauth.rb instead (needed anyway since the
    # middleware stack builds before autoloading is available).
    config.autoload_lib(ignore: %w[assets tasks omniauth active_storage])

    config.x.storage_public_url = ENV.fetch("S3_PUBLIC_URL", "https://voyage.hackclub-assets.com")

    # Before the logger so the secret is stripped from the path before it
    # could get logged. See lib/webhook_token_in_path.rb.
    config.middleware.insert_before Rails::Rack::Logger, WebhookTokenInPath
    config.middleware.insert_before ActionDispatch::Static, PublicFileCache
    config.middleware.insert_before PublicFileCache, StaleAssetFallback

    # Hackatime tokens are encrypted at rest. Keys come from the credentials file, then the
    # environment; development and test fall back to keys derived from the app name so a
    # clone without the master key can still connect Hackatime. Production gets no fallback:
    # a missing key must fail rather than encrypt with a guessable one. The image build's
    # assets:precompile (SECRET_KEY_BASE_DUMMY) has no credentials and never encrypts, so it
    # gets the derived keys too. This lives here rather
    # than in an initializer because a gem can load Active Record during Bundler.require,
    # and the encryption railtie then reads these keys before config/initializers runs.
    stored = Rails.application.credentials.active_record_encryption || {}
    %i[primary_key deterministic_key key_derivation_salt].each do |name|
      value = stored[name].presence || ENV["ACTIVE_RECORD_ENCRYPTION_#{name.to_s.upcase}"].presence
      if value.blank? && (Rails.env.local? || ENV["SECRET_KEY_BASE_DUMMY"].present?)
        value = Digest::SHA256.hexdigest("#{module_parent_name}-#{Rails.env}-#{name}")[0, 32]
      end
      if value.blank?
        raise "Set active_record_encryption.#{name} in the credentials or ACTIVE_RECORD_ENCRYPTION_#{name.to_s.upcase}: " \
              "the Hackatime tokens are stored encrypted and there is no fallback outside development and test."
      end
      config.active_record.encryption.public_send(:"#{name}=", value)
    end

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
  end
end
