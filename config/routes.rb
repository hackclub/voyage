Rails.application.routes.draw do
  root "home#show"

  get "/home", to: "home#overview", as: :overview
  get "/college", to: "college#show", as: :college
  get "/manifest", to: "rails/pwa#manifest", as: :pwa_manifest
  get "/sitemap.xml", to: "sitemaps#show", as: :sitemap, format: false
  get "/robots.txt", to: "sitemaps#robots", as: :robots, format: false

  # Drawn before Active Storage's own routes: uploads go through form posts, so nobody may sign a direct upload.
  post "/rails/active_storage/direct_uploads", to: ->(_env) { [ 404, {}, [] ] }

  post "/auth/:provider", to: "sessions#passthru", as: :auth_request,
       constraints: { provider: /hack_club|hackatime|lapse|slack/ }
  match "/auth/hack_club/callback", to: "sessions#create", via: [ :get, :post ]
  match "/auth/hackatime/callback", to: "hackatime_connections#create", via: [ :get, :post ]
  match "/auth/lapse/callback", to: "lapse_connections#create", via: [ :get, :post ]
  match "/auth/slack/callback", to: "slack_connections#create", via: [ :get, :post ]
  delete "/slack", to: "slack_connections#destroy", as: :slack_connection
  match "/auth/failure", to: "sessions#failure", via: [ :get, :post ]
  delete "/sign_out", to: "sessions#destroy", as: :sign_out
  resource :impersonation, only: :destroy
  resource :heartbeat, only: :create
  delete "/hackatime", to: "hackatime_connections#destroy", as: :hackatime_connection
  get "/hackatime/status", to: "hackatime_connections#status", as: :hackatime_status
  get "/hackatime/picker", to: "hackatime_connections#picker", as: :hackatime_picker
  get "/restricted", to: "hackatime_restrictions#show", as: :hackatime_restriction
  delete "/lapse", to: "lapse_connections#destroy", as: :lapse_connection
  get "/lapse/status", to: "lapse_connections#status", as: :lapse_status
  get "/lapse/link", to: "lapse_connections#link", as: :lapse_link

  resource :landing_visit, only: :create
  post "/onboarding/start", to: "onboarding#start", as: :start_onboarding
  resource :rsvp, only: :create do
    get :avatar
  end
  resource :onboarding_skip, path: "onboarding/skip", only: %i[show update]
  resource :username_availability, path: "usernames/availability", only: :show
  get "/onboarding/:step", to: "onboarding#show", as: :onboarding,
      constraints: { step: Regexp.union(Onboarding::STEPS) }
  patch "/onboarding/:step", to: "onboarding#update",
        constraints: { step: Regexp.union(Onboarding::STEPS) }
  post "/onboarding/:step/accept", to: "onboarding#accept", as: :accept_onboarding,
       constraints: { step: Onboarding::LAST_STEP }
  post "/onboarding/:step/finish", to: "onboarding#finish", as: :finish_onboarding,
       constraints: { step: Onboarding::LAST_STEP }

  get "/invite/:username", to: "invites#show", as: :invite,
      constraints: { username: Usernames::SEGMENT }
  get "/u/:username", to: "profiles#show", as: :profile,
      constraints: { username: Usernames::SEGMENT }
  get "/u/:username/projects", to: "profile_projects#show", as: :profile_projects,
      constraints: { username: Usernames::SEGMENT }
  get "/u/:username/followers", to: "follower_lists#show", as: :profile_followers,
      defaults: { list: "followers" }, constraints: { username: Usernames::SEGMENT }
  get "/u/:username/following", to: "follower_lists#show", as: :profile_following,
      defaults: { list: "following" }, constraints: { username: Usernames::SEGMENT }

  resources :profile_comments, only: %i[create destroy], path: "u/:username/notes"
  resources :guestbook_stickers, only: %i[create update destroy], path: "u/:username/guestbook"

  get "/u/:username/p/:id", to: redirect("/projects/%{id}"), constraints: { username: Usernames::SEGMENT }

  resources :follows, only: %i[create destroy]
  get "/search", to: "people_search#show", as: :people_search
  get "/devlogs/:id", to: "devlog_links#show", as: :devlog_link, constraints: { id: /\d+/ }

  concern :likeable do
    resource :like, only: %i[create destroy]
    resources :likers, only: :index
  end
  resources :devlogs, only: [], concerns: :likeable do
    resources :comments, only: %i[create destroy], controller: "devlog_comments"
  end
  resources :devlog_comments, :profile_comments, only: [], concerns: :likeable

  resources :review_decisions, only: [] do
    resources :comments, only: %i[create destroy], controller: "review_comments" do
      patch :dismiss, on: :member
      patch :restore, on: :member
    end
  end

  get "/feed", to: "feed#show", as: :feed
  get "/feed/popular", to: "feed#popular", as: :popular_feed
  get "/feed/for-you", to: "feed#for_you", as: :for_you_feed
  get "/feed/projects", to: "feed#projects", as: :projects_feed

  resources :campaign_enrollments, only: :create do
    member { post :choose_path }
    member do
      post :claim_reward
      post :decline_reward
    end
  end
  resources :campaign_step_prizes, only: [] do
    member do
      post :claim
      post :decline
    end
  end

  get "/u/:username/card.png", to: "share_cards#show", as: :profile_card,
      constraints: { username: Usernames::SEGMENT }, format: false
  get "/projects/:id/card.png", to: "project_share_cards#show", as: :project_card,
      constraints: { id: /\d+/ }, format: false

  resource :profile_settings, only: [ :show, :update ], path: "profile"
  resource :username, only: :update
  resource :avatar, only: %i[update destroy], controller: "avatars" do
    get :export
  end
  resource :settings, only: [ :show, :update ] do
    get :export
  end
  resource :api_key, only: %i[create destroy]

  namespace :api do
    namespace :v1 do
      resources :shop_items, only: %i[index show], constraints: { id: /\d+/ }
      namespace :review do
        resources :projects, only: %i[index show], constraints: { id: /\d+/ }
      end
    end
  end

  resource :shop, only: :show, controller: "shop" do
    post :skip_tutorial_stickers
    post :met_shopkeeper
  end
  resources :shop_items, only: :show, path: "shop/items" do
    member { get :checkout_addresses }
    resource :save, only: %i[create destroy], controller: "shop_item_saves"
  end
  resources :shop_orders, only: [ :create, :show ], path: "shop/orders" do
    member { post :cancel }
  end

  resource :inventory, only: :show, controller: "inventory"
  resource :coins, only: :show
  resource :streak_today, only: :show
  resources :docs, only: [ :index, :show ], param: :slug, path: "guides"
  get "/docs", to: redirect("/guides")
  get "/docs/:slug", to: redirect("/guides/%{slug}")
  post "notifications/read", to: "notifications#read", as: :read_notifications
  resources :notifications, only: :index
  resources :staff_messages, only: %i[index create]

  get "/map", to: redirect("/home")
  resources :map_regions, only: [ :show ], param: :id, path: "map"

  post "fishing/cast", to: "fishing#cast", as: :fishing_cast
  post "fishing/reel", to: "fishing#reel", as: :fishing_reel
  patch "fishing/gear", to: "fishing#gear", as: :fishing_gear
  post "arcade/start", to: "arcade#start", as: :arcade_start
  get "arcade/run", to: "arcade#show", as: :arcade_run
  post "arcade/step", to: "arcade#step", as: :arcade_step
  post "arcade/finish", to: "arcade#finish", as: :arcade_finish
  resources :boat_purchases, only: :create
  resources :message_boats, only: %i[create destroy] do
    member do
      post :like
      delete :like, action: :unlike
      post :report
    end
  end
  post "rainbow/claim", to: "rainbows#claim", as: :rainbow_claim
  post "tbh/sync", to: "tbh#sync", as: :tbh_sync
  post "tbh/buy", to: "tbh#buy", as: :tbh_buy
  post "tbh/prestige", to: "tbh#prestige", as: :tbh_prestige
  resource :leaderboards, only: :show

  resource :circuit, only: %i[show create update destroy], controller: "circuits" do
    post :join
    resources :nudges, only: :create, controller: "circuit_nudges"
    resources :removals, only: :create, controller: "circuit_removals"
  end
  resources :circuit_invitations, only: %i[create destroy] do
    member do
      post :accept
      post :decline
    end
  end

  resource :tour, only: :create
  resource :identity_check, only: :create
  resource :announcements_read, only: :create, path: "announcements/read"
  resource :quest_board, only: :show, controller: "quests"
  resource :weekly_hours_refresh, only: :create

  resources :badges, only: [] do
    member do
      post :pin
      delete :unpin
    end
  end

  resource :tutorial_project, only: :create
  resources :projects do
    member do
      post :refresh
      post :ship
    end
    resources :devlogs, only: [ :create, :edit, :update, :destroy ] do
      resource :preview, only: :create, controller: "devlog_previews"
    end
    resource :devlog_draft, only: :update do
      resources :attachments, only: [ :create, :destroy ], controller: "devlog_draft_attachments"
      resource :preview, only: :show, controller: "devlog_draft_previews"
    end
    resource :devlog_payout, only: :show
    resources :lapse_timelapses, only: :index
    resource :checks, only: [ :show, :create ], controller: "project_checks"
    resource :ship_note, only: :update
  end

  # Token is optional in the path; WebhookTokenInPath lifts it into a header before the path is logged.
  post "webhooks/fraud/outcome(/:token)", to: "webhooks/fraud#outcome", as: :fraud_webhook
  post "webhooks/slack/events", to: "webhooks/slack#events", as: :slack_events_webhook
  post "webhooks/slack/interactions", to: "webhooks/slack#interactions", as: :slack_interactions_webhook

  # Own namespace, not a corner of /admin: a reviewer isn't an admin.
  namespace :review do
    root "projects#index"
    resources :projects, only: [ :index, :show ] do
      member { post :fetch_hours }
      resources :comments, only: [ :create ]
      resource :lapses, only: [ :show ]
      resource :activity, only: [ :show ]
      resources :lapse_classifications, only: [ :create ]
      # Drafts too: a reviewer can let a false positive through before the owner ships.
      resource :checks, only: [ :show, :create ]
      resource :check_override, only: [ :create ]
      resource :flag, only: [ :create, :destroy ]
      resource :deduction, only: [ :create ]
      # The tagged reviewers, replaced as a set; any reviewer may change it.
      resource :assignment, only: [ :update ]
      resource :decision, only: [ :create ]
      resource :claim, only: [ :create, :destroy ]
      resource :skip, only: [ :create ]
      resources :devlogs, only: [ :update ] do
        member { delete :undo }
      end
    end
    resources :unified_reviews, only: [ :index, :show ] do
      member do
        post :submit
        post :revert
        post :return_review
        post :message
        post :correct_hours
        post :reexport
      end
    end
    resources :returns, only: [ :update ]
    resource :earnings, only: [ :show ]
    resource :bulk_assignment, only: :create
  end

  namespace :fulfilment do
    root "orders#index"
    resources :orders, only: %i[show update] do
      get :export, on: :collection
      get :mailing_export, on: :collection
      post :bulk_approve, on: :collection
      post :bulk_fulfil, on: :collection
      member do
        post :fulfil
        patch :shipping
        patch :buyer_note
        post :refund
        post :reopen
        post :approve
        post :hold
        post :release
        post :reject
      end
    end
  end

  # Mounted apps skip Admin::BaseController, so the role check lives here.
  constraints ->(request) {
    request.session[Impersonation::IMPERSONATOR_KEY].blank? &&
      User.from_session(request.session).then { it&.super_admin? && !it.suspended? }
  } do
    mount Flipper::UI.app(Flipper), at: "/admin/flipper"
  end

  namespace :admin do
    root "dashboard#show"
    get "palette" => "palette#show"
    get "stats" => "stats#show"
    get "audit_log" => "audit_log#index"
    resources :rsvps, only: :index
    resources :message_boats, only: %i[index destroy]
    resources :staff_messages, only: :index do
      post :respond, on: :collection
    end
    resources :reviewer_payouts, only: [] do
      post :pay, on: :collection
      post :spot_check, on: :member
    end
    resources :campaigns do
      member do
        post :publish
        post :unpublish
        post :release_reward
      end
    end
    resource :settings, only: [ :update ] do
      post :lock
      post :unlock
    end
    resources :announcements, except: :show do
      resources :images, only: :destroy, controller: "announcement_images"
    end
    resources :users, only: [ :index, :show, :edit, :update ] do
      post :bulk_message, on: :collection
      member do
        post :suspend
        post :unsuspend
        post :disable_drops
        post :enable_drops
        post :override_hackatime_ban
        post :clear_hackatime_ban_override
        patch :staff_note
        post :message
      end
      resource :impersonation, only: :create
      resources :coin_adjustments, only: [ :create ]
      resources :sticker_grants, only: [ :create, :destroy ]
    end
    resources :projects, only: [ :index, :show, :edit, :update, :destroy ] do
      member do
        post :restore
        post :release
        post :reopen
        post :reject_permanently
        post :allow_reships
      end
    end
    resources :slack_drops, only: [ :index ]
    resources :circuits, only: [ :index ]
    resource :doc_import, only: %i[new create]
    resources :docs, except: :show do
      member { patch :move }
    end

    namespace :shop do
      resource :export, only: :show
      resource :import, only: %i[new create]
      resources :items do
        member do
          post :sale
          patch :end_sale
          patch :restore
          get :versions
        end
        resources :sales, only: %i[edit update destroy] do
          patch :toggle, on: :member
        end
      end
      get "orders", to: redirect("/fulfilment")
    end

    get "config", to: "config#show"
  end

  # Excluded from the route table entirely in prod, not just runtime-refused, since this is destructive.
  if Rails.env.development?
    post "/dev/reset", to: "dev/database#reset", as: :dev_reset
  end

  get "up" => "health#show", as: :rails_health_check
end
