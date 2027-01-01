source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.3"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# PostgreSQL everywhere, so development and the test suite exercise the same
# adapter production does. compose.yml runs one locally.
gem "pg", "~> 1.5"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"
# Action Cable 8.1's adapter requires redis < 6.
gem "redis", ">= 4.0.1", "< 6"
# Active Job backend; production runs it in the separate jobs service (compose.yml).
gem "solid_queue"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 2.0", ">= 2.0.3"
gem "ruby-vips", "~> 2.3", require: false
gem "exiftool_vendored", "~> 13.71", require: false

gem "aws-sdk-s3", require: false

# --- Keep (the app) -----------------------------------------------------
# Every shared piece of UI is a ViewComponent so a redesign is a component edit,
# not a sweep through every view.
gem "view_component"

# Hack Club Auth is a standard OIDC provider; Hackatime is plain OAuth2.
gem "omniauth"
gem "omniauth_openid_connect"
gem "omniauth-oauth2"
gem "omniauth-rails_csrf_protection"

# Talking to the Hackatime REST API.
gem "faraday"
gem "faraday-net_http_persistent"

# Slack Block Kit messages are written as .slocks view templates.
gem "slocks", "~> 0.1.2"

# Devlogs are written in markdown. Rendered with HTML filtered out rather than
# sanitised after the fact, so nothing a participant types can reach a reviewer
# as markup.
gem "redcarpet", "~> 3.6"

# Follows, likes and mentions are the gem's polymorphic join rows; the rules about who may
# follow or like what stay in the app's own models.
gem "socialization", "~> 3.0"

# Reading the prize catalogue spreadsheet. An .xlsx is a zip of XML, so this
# plus REXML from the standard library is the whole parser; `require: false`
# because only the catalogue import task ever loads it.
gem "rubyzip", require: false

# Fulfilment order export. No longer a default gem as of Ruby 3.4.
gem "csv", "~> 3.3", require: false

# Error reporting, tracing and profiling. stackprof must load before sentry-ruby.
gem "stackprof"
gem "sentry-ruby"
gem "sentry-rails"

# Local secrets live in .env, never in the repo.
gem "dotenv-rails", groups: [ :development, :test ]

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
  gem "bullet"
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver"

  # Tests must never touch the real Hack Club Auth or Hackatime.
  gem "webmock"

  # Runs mcp/server.rb in its integration test; the server has its own Gemfile.
  gem "mcp", require: false
end

gem "flipper", "~> 1.5"
gem "flipper-active_record", "~> 1.5"
gem "flipper-ui", "~> 1.5"
