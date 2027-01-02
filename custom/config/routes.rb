# frozen_string_literal: true

# Routes of the overlay. Evaluated inside Chatwoot's route set, before its own
# routes (see custom/config/overlay.rb). What belongs to an account lives under
# /api/v1/accounts/:account_id/inclamo/ and asks for a member of that account.
# The routes under /inclamo/ belong to the installation and take no sign-in:
# the instance's health, signed widget images, the signed support intake,
# TikTok Shop's signed webhook and authorization callback, the return from a
# marketplace's sign-in, the two addresses of signing in with Google and the two
# of signing up on the website.

# Health of the instance for a monitor outside the machine: 200, or 503 with
# the names of the failing checks (Inclamo::Health).
get '/inclamo/health', to: 'inclamo/health#show', defaults: { format: 'json' }

# The store app's calls (docs/app-provisioning.md, and docs/app-storefront-chat.md
# for the storefront chat). Drawn only where the operator set the shared
# secret: any other installation answers them as it answers every unknown
# address.
if Inclamo::Provisioning.enabled?
  # The one-time address a staff member's entry gives (docs/app-admin-entry.md);
  # InclamoSecretPath has taken the token out of the path.
  get '/inclamo/entry', to: 'inclamo/entry#show', format: false
  scope '/inclamo/provisioning/stores/:shop_domain', controller: 'inclamo/provisioning/stores',
                                                     constraints: { shop_domain: %r{[^/]+} } do
    put '', action: :update, format: false
    get '', action: :show, format: false
    post 'removal', action: :removal, format: false
    put 'storefront-chat', controller: 'inclamo/provisioning/storefront_chats', action: :update, format: false
    get 'storefront-chat', controller: 'inclamo/provisioning/storefront_chats', action: :show, format: false
    # The store's AI agent (docs/app-agent-connection.md).
    put 'agent', controller: 'inclamo/provisioning/agents', action: :update, format: false
    get 'agent', controller: 'inclamo/provisioning/agents', action: :show, format: false
    delete 'agent', controller: 'inclamo/provisioning/agents', action: :destroy, format: false
    # A staff member comes in from the store app (docs/app-admin-entry.md).
    post 'entry', controller: 'inclamo/provisioning/entries', action: :create, format: false
    # Shopify asked to erase the store (docs/app-store-erasure.md).
    post 'erasure', controller: 'inclamo/provisioning/erasures', action: :create, format: false
    # Shopify's requests about one shopper, and how many of them wait (the same document).
    scope 'shoppers', controller: 'inclamo/provisioning/shopper_requests', format: false do
      post 'erasure', action: :erasure
      post 'data-request', action: :data_request
      get 'requests', action: :counts
    end
  end
  # The same app about an account of a website (docs/app-website-account.md):
  # the pages of its site, to become articles.
  scope '/inclamo/provisioning/accounts/:account_id' do
    put 'site-pages', controller: 'inclamo/provisioning/site_pages', action: :update, format: false
    put 'agent', controller: 'inclamo/provisioning/agents', action: :update, format: false
    get 'agent', controller: 'inclamo/provisioning/agents', action: :show, format: false
    delete 'agent', controller: 'inclamo/provisioning/agents', action: :destroy, format: false
  end
end

# The page of an invitation's link, and the person's yes (Inclamo::Invitation);
# InclamoSecretPath has taken the secret out of the path. Asked at each request:
# without the store app's secret nobody is invited this way.
constraints(->(_request) { Inclamo::Provisioning.enabled? }) do
  get '/inclamo/invitation', to: 'inclamo/invitation#show', format: false
  post '/inclamo/invitation', to: 'inclamo/invitation#create', format: false
end

# The letter to a person's new e-mail address links to a page of the dashboard,
# which finishes the change as it opens. Where that person is not signed in it
# would finish nothing, and this page says what to do (Inclamo::ChangedAddress).
constraints(->(request) { Inclamo::ChangedAddress.elsewhere?(request) }) do
  get '/app/auth/confirmation', to: 'inclamo/changed_address#show', format: false
end

# Signing in with Google (Inclamo::GoogleSignIn): where the login page's button
# leads, and where Google sends the person's browser back to. Whether they are
# open is asked at each request; closed, they are unknown addresses.
constraints(->(_request) { Inclamo::GoogleSignIn.open? }) do
  get '/inclamo/sign-in/google', to: 'inclamo/google_sign_in#start', format: false
  get '/inclamo/google/callback', to: 'inclamo/google_sign_in#callback', format: false
end

# Making an account without a Shopify store (Inclamo::WebsiteSignUp): the page,
# and where its form leads. Asked at each request too, and closed unless the
# operator opened it. Google sends the browser back to the address above.
constraints(->(_request) { Inclamo::WebsiteSignUp.open? }) do
  get '/inclamo/sign-up', to: 'inclamo/website_sign_up#show', format: false
end
constraints(->(_request) { Inclamo::WebsiteSignUp.google_open? }) do
  post '/inclamo/sign-up/google', to: 'inclamo/website_sign_up#google', format: false
end
# By e-mail: the request for a letter, the page its link opens, whose secret
# InclamoSecretPath has taken out of the path, and the password sent from there.
constraints(->(_request) { Inclamo::WebsiteSignUp.email_open? }) do
  post '/inclamo/sign-up/email', to: 'inclamo/website_sign_up#email', format: false
  get '/inclamo/sign-up/confirm', to: 'inclamo/website_sign_up_confirmation#show', format: false
  post '/inclamo/sign-up/confirm', to: 'inclamo/website_sign_up_confirmation#create', format: false
end

# Signed delivery of validated website-widget images.
get '/inclamo/widget-images/:id', to: 'inclamo/widget_images#show'

# TikTok Shop (docs/tiktok-shop-channel.md): TikTok's signed webhook, and the
# address TikTok sends the seller's browser back to after authorizing the app.
post '/inclamo/tiktok-shop/webhooks', to: 'inclamo/tiktok_shop/webhooks#create', format: false
get '/inclamo/tiktok-shop/callback', to: 'inclamo/tiktok_shop/callbacks#show', format: false

# Marketplaces with a sign-in: where the platform sends the seller's browser
# back. The address is entered in the application at the platform
# (Inclamo::Marketplaces.return_url), so it does not change.
get '/inclamo/olx/callback', to: 'inclamo/marketplaces/callbacks#show', defaults: { platform: 'olx' }, format: false

scope '/inclamo/support/v1', controller: 'inclamo/support/intake', defaults: { format: 'json' } do
  post 'register', action: :register
  post 'submissions', action: :submit
  post 'uploads', action: :upload
  get 'events', action: :sync
  post 'requests/:id/reconcile', action: :reconcile
  get 'requests/:id/attachments/:file_id', action: :attachment
  post 'recipients', action: :recipients
  post 'recipients/verify', action: :verify_recipient
end

namespace :api, defaults: { format: 'json' } do
  namespace :v1 do
    # The website widget's own calls, with its website and visitor tokens:
    # a voice session (docs/ai-connector.md §1.5).
    namespace :widget do
      namespace :inclamo do
        resources :voice_sessions, only: [:create]
      end
    end
    resources :accounts, only: [] do
      scope module: :accounts do
        namespace :inclamo do
          resources :website_widgets, only: [:show, :update] do
            get :preview, on: :member
          end
          scope :support, controller: :support do
            get 'metadata', action: :metadata
            post 'uploads', action: :upload
            get 'requests', action: :index
            post 'requests', action: :create
            get 'requests/:id', action: :show
            post 'requests/:id/replies', action: :reply
            post 'requests/:id/read', action: :read
            post 'requests/:id/retry/:uuid', action: :retry_delivery
            get 'requests/:id/attachments/:file_id', action: :attachment
            get 'requests/:id/uploads/:file_id', action: :upload_download
            post 'requests/:id/recipient', action: :recipient
            post 'requests/:id/recipient/verify', action: :verify_recipient
          end
          resource :workspace_layout, only: [:show, :update, :destroy] do
            get :administration
            put :administer
          end
          resource :status, only: [:show], controller: 'status'
          resource :setup, only: [:show, :update], controller: 'setup' do
            post :complete
          end
          resources :order_roles, only: [:index, :create, :update, :destroy]
          # Whom the account asked to join and who has not answered (capability account-invitation).
          resources :invitations, only: [:index, :destroy] do
            post :send_again, on: :member
          end
          resources :ai_policies, only: [:index, :update]
          post 'article_previews/:id', to: 'article_previews#create'
          scope 'conversations/:conversation_id' do
            resources :ai_proposals, only: [:index], controller: '/api/v1/accounts/inclamo/ai_proposals' do
              member do
                post :approve
                post :reject
                post :refresh
                post :verify_identity
              end
            end
          end
          resources :rule_presets, only: [:index, :update]
          resources :team_queues, only: [:index, :update] do
            post :reorder, on: :collection
            post :restore, on: :member
            # Per queue: overdue, soon and other conversations, for the header widget.
            get :sla_overview, on: :collection
          end
          resources :macro_previews, only: [:create]
          resources :macro_confirmations, only: [:create]
          resources :discount_presets, only: [:index, :create, :update, :destroy]
          resources :discount_grants, only: [:index, :create, :destroy]
          resources :sla_policies, only: [:index, :create, :update, :destroy] do
            collection do
              post :reorder
              get :summary
            end
          end
          get 'conversations/:conversation_id/sla', to: '/api/v1/accounts/inclamo/conversation_slas#show'
          # Whether a shopper of Messenger or Instagram may be answered now (capability meta-human-agent).
          get 'conversations/:conversation_id/reply_window', to: '/api/v1/accounts/inclamo/reply_windows#show'
          # The timers of a page of a conversation list, for the SLA badge.
          get 'conversation_slas', to: '/api/v1/accounts/inclamo/conversation_sla_batches#index'
          # A finished call of the AI phone agent (docs/ai-connector-calls.md).
          post 'calls', to: '/api/v1/accounts/inclamo/ai_calls#create'
          # What the AI agent decides about a shopper's comments (docs/ai-connector.md §5.6).
          post 'comment-turns/:turn_id/decision', to: '/api/v1/accounts/inclamo/ai_comment_turns#decide'
          # The ticket of a request about one shopper, and its actions (administrators only).
          resources :shopper_requests, only: [:show] do
            member do
              post 'delete', action: :erase
              post :hold
              post :lift
              post :answered
            end
          end
          namespace :ai do
            resource :connection, only: [:show, :create, :update, :destroy], controller: '/api/v1/accounts/inclamo/ai_connections'
            # The merchant's personas, read and switched through the AI service (docs/ai-connector.md §1.6).
            get 'connection/personas', to: '/api/v1/accounts/inclamo/ai_personas#show'
            put 'connection/personas', to: '/api/v1/accounts/inclamo/ai_personas#update'
            # The agent of an account of a website: what it answers from, the move of the site into
            # articles, the help center they are in, and connecting the agent again.
            resource :website_agent, only: [:show], controller: '/api/v1/accounts/inclamo/website_agents' do
              post :move
              put :help_center
              post :connect
            end
            # The AI service says that it can take no voice calls, or can again (docs/ai-connector.md §5.9).
            put 'voice', to: '/api/v1/accounts/inclamo/ai_voice#update'
            scope 'conversations/:conversation_id', controller: '/api/v1/accounts/inclamo/ai_conversations' do
              get 'messages', action: :messages
              post 'reply', action: :reply
              post 'labels', action: :labels
              get 'orders', action: :orders
              post 'proposals', action: :propose
              get 'proposals/:id', action: :proposal
              post 'proposals/:id/execute', action: :execute
            end
            # A TikTok Shop conversation's orders, products and cards (docs/ai-connector.md §5.5).
            scope 'conversations/:conversation_id/tiktok' do
              get 'orders', to: '/api/v1/accounts/inclamo/ai_tiktok_shop_orders#index'
              get 'orders/:order_id', to: '/api/v1/accounts/inclamo/ai_tiktok_shop_orders#show'
              get 'products', to: '/api/v1/accounts/inclamo/ai_tiktok_shop_products#index'
              post 'cards', to: '/api/v1/accounts/inclamo/ai_tiktok_shop_cards#create'
            end
          end
          # The account's TikTok Shop connections and a TikTok Shop conversation's
          # section (docs/tiktok-shop-channel.md).
          namespace :tiktok_shop do
            get 'connections', to: '/api/v1/accounts/inclamo/tiktok_shop_connections#index'
            post 'connections/connect', to: '/api/v1/accounts/inclamo/tiktok_shop_connections#connect'
            delete 'connections/:id', to: '/api/v1/accounts/inclamo/tiktok_shop_connections#destroy'
            scope 'conversations/:conversation_id' do
              get 'panel', to: '/api/v1/accounts/inclamo/tiktok_shop_panels#show'
              get 'orders/:order_id', to: '/api/v1/accounts/inclamo/tiktok_shop_panels#order'
              get 'products', to: '/api/v1/accounts/inclamo/tiktok_shop_products#index'
              post 'cards', to: '/api/v1/accounts/inclamo/tiktok_shop_cards#create'
            end
          end
          # The account's shops on marketplaces, connected with a key of the
          # platform or by signing in there (administrators only).
          namespace :marketplaces do
            get 'connections', to: '/api/v1/accounts/inclamo/marketplace_connections#index'
            post 'connections', to: '/api/v1/accounts/inclamo/marketplace_connections#create'
            put 'connections/:id/credentials', to: '/api/v1/accounts/inclamo/marketplace_connections#replace_credentials'
            put 'connections/:id/authors', to: '/api/v1/accounts/inclamo/marketplace_authors#update'
            delete 'connections/:id', to: '/api/v1/accounts/inclamo/marketplace_connections#destroy'
            post 'authorizations', to: '/api/v1/accounts/inclamo/marketplace_authorizations#create'
            # What everybody reads of these shops, and their answers: for the
            # members of the shops' inboxes.
            get 'public-texts', to: '/api/v1/accounts/inclamo/marketplace_public_texts#index'
            get 'public-texts/:id', to: '/api/v1/accounts/inclamo/marketplace_public_texts#show'
            post 'public-texts/:id/answers', to: '/api/v1/accounts/inclamo/marketplace_public_texts#answer'
          end
          # Published posts and Reels of the account's Facebook Pages and Instagram
          # accounts, the product or link bound to each, and their comments: what
          # Meta allows, what an administrator set up, and the comments themselves.
          namespace :meta do
            get 'publications', to: '/api/v1/accounts/inclamo/meta_publications#index'
            post 'publications/more', to: '/api/v1/accounts/inclamo/meta_publications#more'
            get 'products', to: '/api/v1/accounts/inclamo/meta_products#index'
            get 'bindings', to: '/api/v1/accounts/inclamo/meta_bindings#index'
            get 'binding', to: '/api/v1/accounts/inclamo/meta_bindings#show'
            put 'binding', to: '/api/v1/accounts/inclamo/meta_bindings#update'
            delete 'binding', to: '/api/v1/accounts/inclamo/meta_bindings#destroy'
            get 'comments', to: '/api/v1/accounts/inclamo/meta_comments#index'
            post 'comments', to: '/api/v1/accounts/inclamo/meta_comments#create'
            patch 'comments', to: '/api/v1/accounts/inclamo/meta_comments#update'
            post 'comments/access', to: '/api/v1/accounts/inclamo/meta_comments#access'
            post 'comments/subscription', to: '/api/v1/accounts/inclamo/meta_comments#subscription'
            get 'comment-threads', to: '/api/v1/accounts/inclamo/meta_comment_threads#index'
            post 'comment-threads/refresh', to: '/api/v1/accounts/inclamo/meta_comment_threads#refresh'
            get 'comment-threads/:id', to: '/api/v1/accounts/inclamo/meta_comment_threads#show'
            post 'comment-threads/:id/take', to: '/api/v1/accounts/inclamo/meta_comment_threads#take'
            post 'comment-threads/:id/return', to: '/api/v1/accounts/inclamo/meta_comment_threads#give_back'
            post 'comment-threads/:id/draft', to: '/api/v1/accounts/inclamo/meta_comment_threads#prepare'
            post 'comment-turns/:id/approve', to: '/api/v1/accounts/inclamo/meta_comment_turns#approve'
            post 'comment-turns/:id/reject', to: '/api/v1/accounts/inclamo/meta_comment_turns#reject'
            post 'comment-items/:id/replies', to: '/api/v1/accounts/inclamo/meta_comment_items#reply'
            post 'comment-items/:id/hide', to: '/api/v1/accounts/inclamo/meta_comment_items#hide'
            post 'comment-items/:id/show', to: '/api/v1/accounts/inclamo/meta_comment_items#unhide'
            delete 'comment-items/:id', to: '/api/v1/accounts/inclamo/meta_comment_items#destroy'
          end
          # Message templates of the account's WhatsApp Cloud API numbers.
          resource :whatsapp_templates, only: [:create, :destroy] do
            post :refresh
          end
          namespace :shopify do
            resource :connection, only: [:show, :create, :destroy], controller: '/api/v1/accounts/inclamo/shopify_connections' do
              post :recheck
            end
            scope 'conversations/:conversation_id', controller: '/api/v1/accounts/inclamo/conversation_panels' do
              get 'panel', action: :show
              get 'lookup', action: :lookup
              get 'marks', action: :marks
              post 'customer', action: :choose_customer
              delete 'customer', action: :forget_customer
              put 'order', action: :mark_order
              delete 'order', action: :clear_order
            end
            scope 'conversations/:conversation_id' do
              post 'actions/refund_preview', to: '/api/v1/accounts/inclamo/order_actions#refund_preview'
              post 'actions/cancel_preview', to: '/api/v1/accounts/inclamo/order_actions#cancel_preview'
              post 'actions/new_order_preview', to: '/api/v1/accounts/inclamo/order_actions#new_order_preview'
              get 'actions/new_order_prefill', to: '/api/v1/accounts/inclamo/order_actions#new_order_prefill'
              get 'products', to: '/api/v1/accounts/inclamo/products#index'
              post 'actions/edit_items_preview', to: '/api/v1/accounts/inclamo/order_actions#edit_items_preview'
              resources :actions, only: [:index, :create, :show], controller: '/api/v1/accounts/inclamo/order_actions'
            end
          end
        end
      end
    end
  end
end
