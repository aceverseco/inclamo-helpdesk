# frozen_string_literal: true

# Routes of the overlay. Evaluated inside Chatwoot's route set, before its own
# routes (see custom/config/overlay.rb). What belongs to an account lives under
# /api/v1/accounts/:account_id/inclamo/ and asks for a member of that account.
# The routes under /inclamo/ belong to the installation and take no sign-in:
# the instance's health, signed widget images, the signed support intake,
# TikTok Shop's signed webhook and authorization callback, and those of the
# comments under TikTok videos.

# Health of the instance for a monitor outside the machine: 200, or 503 with
# the names of the failing checks (Inclamo::Health).
get '/inclamo/health', to: 'inclamo/health#show', defaults: { format: 'json' }

# The store app's calls (docs/app-provisioning.md, and docs/app-storefront-chat.md
# for the storefront chat). Drawn only where the operator set the shared
# secret: any other installation answers them as it answers every unknown
# address.
if Inclamo::Provisioning.enabled?
  # The one-time address a staff member's entry gives (docs/app-admin-entry.md);
  # InclamoEntryPath has taken the token out of the path.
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
end

# Signed delivery of validated website-widget images.
get '/inclamo/widget-images/:id', to: 'inclamo/widget_images#show'

# TikTok Shop (docs/tiktok-shop-channel.md): TikTok's signed webhook, and the
# address TikTok sends the seller's browser back to after authorizing the app.
post '/inclamo/tiktok-shop/webhooks', to: 'inclamo/tiktok_shop/webhooks#create', format: false
get '/inclamo/tiktok-shop/callback', to: 'inclamo/tiktok_shop/callbacks#show', format: false

# Comments under TikTok videos (docs/social-comments.md): TikTok's signed webhook,
# and the address its authorization page sends the browser back to. TikTok wants
# that one with a slash at its end, which Rails takes for the same address.
post '/inclamo/comments/tiktok/webhook', to: 'inclamo/comments/tiktok/webhooks#create', format: false
get '/inclamo/comments/tiktok/callback', to: 'inclamo/comments/tiktok/callbacks#show', format: false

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
          # The timers of a page of a conversation list, for the SLA badge.
          get 'conversation_slas', to: '/api/v1/accounts/inclamo/conversation_sla_batches#index'
          # A finished call of the AI phone agent (docs/ai-connector-calls.md).
          post 'calls', to: '/api/v1/accounts/inclamo/ai_calls#create'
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
            # The comment the agent has, and what it proposes for it (docs/ai-connector.md §5.6).
            scope 'conversations/:conversation_id/comment' do
              get '', to: '/api/v1/accounts/inclamo/ai_comments#show'
              post 'actions', to: '/api/v1/accounts/inclamo/ai_comments#act'
              post 'finish', to: '/api/v1/accounts/inclamo/ai_comments#finish'
              put 'suggested-product', to: '/api/v1/accounts/inclamo/ai_comments#suggest_product'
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
          # Comments under Facebook, Instagram and TikTok posts (docs/social-comments.md).
          # The task of each address is its controller's; `items` are comments.
          scope 'comments' do
            get 'accounts', to: '/api/v1/accounts/inclamo/comment_accounts#index'
            patch 'accounts/:id', to: '/api/v1/accounts/inclamo/comment_accounts#update'
            post 'accounts/:id/recheck', to: '/api/v1/accounts/inclamo/comment_accounts#recheck'
            post 'tiktok/connect', to: '/api/v1/accounts/inclamo/comment_tiktok#connect'
            delete 'tiktok/accounts/:id', to: '/api/v1/accounts/inclamo/comment_tiktok#destroy'
            get 'waiting', to: '/api/v1/accounts/inclamo/comment_posts#waiting'
            get 'posts', to: '/api/v1/accounts/inclamo/comment_posts#index'
            get 'posts/:id', to: '/api/v1/accounts/inclamo/comment_posts#show'
            get 'posts/:post_id/conversations', to: '/api/v1/accounts/inclamo/comment_conversations#index'
            put 'posts/:post_id/product', to: '/api/v1/accounts/inclamo/comment_products#update'
            delete 'posts/:post_id/product', to: '/api/v1/accounts/inclamo/comment_products#destroy'
            get 'products', to: '/api/v1/accounts/inclamo/comment_products#index'
            get 'conversations/:conversation_id/card', to: '/api/v1/accounts/inclamo/comment_cards#show'
            # The AI agent in the comments: its switch and modes, and its drafts.
            get 'conversations/:conversation_id/agent', to: '/api/v1/accounts/inclamo/comment_agents#conversation'
            get 'agent', to: '/api/v1/accounts/inclamo/comment_agents#show'
            put 'agent', to: '/api/v1/accounts/inclamo/comment_agents#update'
            put 'agent/modes/:category', to: '/api/v1/accounts/inclamo/comment_agents#mode'
            post 'agent/stops/:id/lift', to: '/api/v1/accounts/inclamo/comment_agents#lift'
            get 'drafts', to: '/api/v1/accounts/inclamo/comment_drafts#index'
            post 'drafts/:id/send', to: '/api/v1/accounts/inclamo/comment_drafts#send_out'
            post 'drafts/:id/reject', to: '/api/v1/accounts/inclamo/comment_drafts#reject'
            scope 'items/:comment_id' do
              post 'hide', to: '/api/v1/accounts/inclamo/comment_actions#hide'
              delete 'hide', to: '/api/v1/accounts/inclamo/comment_actions#show_again'
              post 'like', to: '/api/v1/accounts/inclamo/comment_actions#like'
              delete 'like', to: '/api/v1/accounts/inclamo/comment_actions#unlike'
              delete '', to: '/api/v1/accounts/inclamo/comment_actions#destroy'
              post 'private_message', to: '/api/v1/accounts/inclamo/comment_private_messages#create'
              get 'private_message/draft', to: '/api/v1/accounts/inclamo/comment_message_drafts#show'
            end
          end
          # Published posts and Reels of the account's Facebook Pages and Instagram
          # accounts, the product or link bound to each, and their comments: what
          # Meta allows and what an administrator set up.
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
            post 'comments/access', to: '/api/v1/accounts/inclamo/meta_comments#access'
            post 'comments/subscription', to: '/api/v1/accounts/inclamo/meta_comments#subscription'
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
