ARG RUBY_VERSION=3.4.13
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

WORKDIR /rails

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips tzdata-legacy imagemagick perl postgresql-client && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test"

FROM base AS build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

COPY . .

RUN bundle exec bootsnap precompile app/ lib/

RUN SECRET_KEY_BASE_DUMMY=1 APP_URL=http://build.invalid SLACK_DISABLED=1 FRAUD_WEBHOOK_DISABLED=1 \
    ./bin/rails assets:precompile

FROM base

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R rails:rails db log storage tmp
USER 1000:1000

ENTRYPOINT ["/rails/bin/docker-entrypoint"]

EXPOSE 80
# Thruster cuts off slow uploads after 30 seconds by default. Its write timeout starts once the headers are read,
# so it has to outlast the read timeout.
ENV HTTP_READ_TIMEOUT="300" \
    HTTP_WRITE_TIMEOUT="360"
# /up answers 503 until lib/warm_up.rb finishes. 8 retries cover boot plus warm-up when no start period is applied.
HEALTHCHECK --interval=15s --timeout=5s --start-period=90s --retries=8 CMD ["/rails/bin/healthcheck"]
CMD ["./bin/thrust", "./bin/rails", "server"]
