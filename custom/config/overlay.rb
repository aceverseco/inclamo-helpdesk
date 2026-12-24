# frozen_string_literal: true

# Wires custom/ into the application. Loaded once by
# config/initializers/00_inclamo_overlay.rb, before the autoloader is set up.
# The overlay's own constants are autoloaded, not defined here.

overlay_root = Rails.root.join('custom')
loader = Rails.autoloaders.main

# Chatwoot's extension hook (`prepend_mod_with` and friends) walks the
# namespaces `Enterprise` and `Custom` whenever custom/ exists, and raises when
# one of them is not defined at all (v4.19.1: `false&.const_defined?` in
# config/initializers/01_inject_enterprise_edition_module.rb). The Community
# Edition has no `Enterprise`, and `Custom` exists only once we extend a core
# class. Two empty namespaces keep the hook working; they carry no code.
%i[Enterprise Custom].each do |namespace|
  Object.const_set(namespace, Module.new) unless Object.const_defined?(namespace, false)
end

# Code: every directory under custom/app (except views and frontend sources)
# and custom/lib become autoload roots. They are eager loaded in production
# together with the rest of the application.
Dir[overlay_root.join('app/*').to_s].each do |dir|
  next unless File.directory?(dir)
  next if %w[views javascript assets].include?(File.basename(dir))

  loader.push_dir(dir)
end

overlay_lib = overlay_root.join('lib')
if overlay_lib.exist?
  loader.push_dir(overlay_lib.to_s)
  loader.ignore(overlay_lib.join('tasks').to_s)
end

# Middleware lives for the process lifetime, outside the reloadable loader.
body_limit = overlay_lib.join('inclamo_support_body_limit.rb')
loader.ignore(body_limit.to_s)
require body_limit
Rails.application.config.middleware.insert_before(0, InclamoSupportBodyLimit)
provisioning_header = overlay_lib.join('inclamo_provisioning_header.rb')
loader.ignore(provisioning_header.to_s)
require provisioning_header
Rails.application.config.middleware.insert_before(0, InclamoProvisioningHeader)
# The one-time entry address's token is taken out of the path before the
# request log sees it (InclamoEntryPath).
entry_path = overlay_lib.join('inclamo_entry_path.rb')
loader.ignore(entry_path.to_s)
require entry_path
Rails.application.config.middleware.insert_before(0, InclamoEntryPath)

# Views: the overlay's templates are found before Chatwoot's, so a template of
# the same path stands in for theirs (each one is recorded in CHATWOOT_FILES).
overlay_views = overlay_root.join('app/views').to_s
ActiveSupport.on_load(:action_controller) { prepend_view_path(overlay_views) }

# Routes: drawn before Chatwoot's own on every (re)load of the route set.
overlay_routes = overlay_root.join('config/routes.rb')
if overlay_routes.exist?
  Rails.application.routes.prepend do
    instance_eval(File.read(overlay_routes), overlay_routes.to_s)
  end
end

# Store facts are written, and the order a customer names is tied, before
# Chatwoot evaluates the automation rules of a new conversation. The listener
# has no extension hook of its own, so the overlay prepends to it here, again
# after every reload of the code.
Rails.application.config.to_prepare do
  AutomationRuleListener.prepend(Inclamo::StoreFactsBeforeRules)
  Public::Api::V1::Portals::ArticlesController.prepend(Inclamo::ArticlePreview::PublicGuard)
  SuperAdmin::Devise::SessionsController.prepend(Inclamo::Authentication::SuperAdminSession)
  Message.include(Inclamo::Support::NativeEvents)
  Conversation.include(Inclamo::Support::NativeEvents)
end

# Order steps in macros (see Inclamo::Shopify::MacroSteps). Chatwoot's hook
# only includes modules, which cannot replace a method the class defines, so
# these are prepended here, again after every reload.
Rails.application.config.to_prepare do
  Macro.prepend(Inclamo::Shopify::MacroSteps::Validation)
  Macros::ExecutionService.prepend(Inclamo::Shopify::MacroSteps::Execution)
  MacrosExecutionJob.prepend(Inclamo::Shopify::MacroSteps::Job)
  Api::V1::Accounts::MacrosController.prepend(Inclamo::Shopify::MacroSteps::ExecutionGuard)
end

# The product's name in place of Chatwoot's default (Inclamo::Brand).
Rails.application.config.to_prepare do
  ConfigLoader.prepend(Inclamo::Brand::InstallationDefaults)
  DashboardController.prepend(Inclamo::Brand::DashboardName)
end

# Nothing is reported to Chatwoot's hub (Inclamo::QuietHub): the daily version
# check, the registration at onboarding and events return without a request.
Rails.application.config.to_prepare do
  ChatwootHub.singleton_class.prepend(Inclamo::QuietHub)
end

# Credentials of a store connection, the AI agent's connection code and the
# in-product support's signed material never reach the request log.
Rails.application.config.filter_parameters |= [:client_secret, :access_token, :connection_code, :address, :note]
Rails.application.config.filter_parameters |= [:private_key, :signature, :verification_digest, :code, :bytes]
# The content of a filed call (Api::V1::Accounts::Inclamo::AiCallsController):
# its turns, record and caller. Whole names only, so no other parameter is hidden.
Rails.application.config.filter_parameters |= [/\Aturns\z/, /\Arecord\z/, /\Acaller\z/, /\Arecording_url\z/, /\Aline\z/]

# The store app's provisioning calls (Inclamo::Provisioning): the one-time
# password link and the named person never reach the request log.
Rails.application.config.filter_parameters |= [:password_setup_url, 'admin.email', 'admin.name']
# Nor does the shopper of a request about one shopper (docs/app-store-erasure.md).
Rails.application.config.filter_parameters |= ['shopper.email', 'shopper.phone']
# A staff member's entry: the email the app names.
Rails.application.config.filter_parameters |= ['staff.email']
# TikTok Shop: the seller's tokens and authorization code (the callback's
# `code` is hidden above, its single-use `state` here, as a whole name), the
# app's secret, and the content of a buyer's message in TikTok's webhook.
Rails.application.config.filter_parameters |= [:refresh_token, :auth_code, :app_secret, 'data.content', /\Astate\z/]

# Comments (docs/social-comments.md): the comments of Instagram's webhook, and
# the text of a private message to a commenter.
Rails.application.config.filter_parameters |= ['changes.value', /\Aprivate_text\z/]
# What the AI agent writes to a commenter, and its draft as a person edited it.
# Whole names only.
Rails.application.config.filter_parameters |= [/\Atext\z/, /\Aintroduction\z/]
# TikTok's webhook has the comment in `content`, as JSON of its own. Other calls
# have a parameter of that name, so it is hidden in that webhook only.
Rails.application.config.filter_parameters |= [
  lambda do |key, value, params|
    value.replace('[FILTERED]') if key == 'content' && value.is_a?(String) && params.respond_to?(:key?) && params.key?('user_openid')
  end
]

# The limits of those calls are Rack::Attack rules, added once Chatwoot's own
# are in place (Inclamo::Provisioning::Limits).
Rails.application.config.after_initialize { Inclamo::Provisioning::Limits.install }
# A staff member's entry has limits of its own, after those
# (Inclamo::Provisioning::EntryLimits).
Rails.application.config.after_initialize { Inclamo::Provisioning::EntryLimits.install }

# Deliveries to the AI service are recorded (Inclamo::Ai::DeliveryRecorder).
# Chatwoot's webhook sender has no extension hook, so it is prepended here,
# again after every code reload.
Rails.application.config.to_prepare do
  Webhooks::Trigger.prepend(Inclamo::Ai::DeliveryRecorder) unless Webhooks::Trigger.ancestors.include?(Inclamo::Ai::DeliveryRecorder)
end

# A TikTok Shop inbox's replies go to TikTok, not out by email as Chatwoot
# sends an API inbox's (Inclamo::TiktokShop::SendReplyRouting), and a comments
# inbox's are published under the post. The job has no extension hook, so it is
# prepended here, again after every code reload.
Rails.application.config.to_prepare do
  SendReplyJob.prepend(Inclamo::TiktokShop::SendReplyRouting) unless SendReplyJob.ancestors.include?(Inclamo::TiktokShop::SendReplyRouting)
end

# The dashboard's page says whether this installation has a TikTok Shop app and
# whether comments are on (Inclamo::TiktokShop::DashboardConfig). Prepended again
# after every reload.
Rails.application.config.to_prepare do
  DashboardController.prepend(Inclamo::TiktokShop::DashboardConfig)
end

# Comments under posts and Reels: the dashboard's page says whether this
# installation offers them (Inclamo::Meta::DashboardConfig), and the one
# subscription a Page has at Meta stays right when Chatwoot writes it
# (Inclamo::Meta::ConnectedPage). Prepended again after every reload.
Rails.application.config.to_prepare do
  DashboardController.prepend(Inclamo::Meta::DashboardConfig)
  Channel::FacebookPage.prepend(Inclamo::Meta::ConnectedPage)
end

# Chatwoot's public inbox API serves nothing of a TikTok Shop inbox: a buyer's
# contact is named there by TikTok's buyer id, which is not a secret
# (Inclamo::TiktokShop::PublicInboxGuard). Nor of a comments inbox, whose
# contacts are named by the platform's ids. Prepended again after every reload.
Rails.application.config.to_prepare do
  unless Public::Api::V1::InboxesController.ancestors.include?(Inclamo::TiktokShop::PublicInboxGuard)
    Public::Api::V1::InboxesController.prepend(Inclamo::TiktokShop::PublicInboxGuard)
  end
end

# Comments under Facebook and Instagram posts (docs/social-comments.md): their
# events are taken out of the two webhooks of Meta's messages, and deleting a
# published reply deletes it on the platform first. None of the three classes has
# an extension hook for this, so they are prepended here, again after every
# reload. The facebook-messenger library is not reloaded with the application, so
# its server keeps the first module it was given: a second one would take every
# event twice.
Rails.application.config.to_prepare do
  server = Facebook::Messenger::Server
  server.prepend(Inclamo::Comments::FacebookWebhook) if server.ancestors.none? { |one| one.name == 'Inclamo::Comments::FacebookWebhook' }
  unless Webhooks::InstagramEventsJob.ancestors.include?(Inclamo::Comments::InstagramWebhook)
    Webhooks::InstagramEventsJob.prepend(Inclamo::Comments::InstagramWebhook)
    # The arguments are the webhook's body, and now hold comments.
    Webhooks::InstagramEventsJob.log_arguments = false
  end
  messages = Api::V1::Accounts::Conversations::MessagesController
  messages.prepend(Inclamo::Comments::MessageDeletion) unless messages.ancestors.include?(Inclamo::Comments::MessageDeletion)
end

# Locales of the overlay's backend messages.
I18n.load_path += Dir[overlay_root.join('config/locales/**/*.yml').to_s]

# The overlay's tables are created by its own migrations (see
# Inclamo::Overlay::Migrations), so they stay out of Chatwoot's schema dump.
ActiveRecord::SchemaDumper.ignore_tables |= [/\Ainclamo_/]

# The periodic check for missed SLA targets (design D4 of sla-timers), next to
# Chatwoot's own schedule. sidekiq-cron looks for due jobs every 30 seconds, so
# a shorter interval (the end-to-end stack uses a few seconds) shortens that too.
if defined?(Sidekiq::Cron::Job)
  Rails.application.reloader.to_prepare do
    next unless Sidekiq.server?

    seconds = Inclamo::Sla.check_seconds
    Sidekiq::Cron.configure do |config|
      config.cron_poll_interval = seconds if seconds < config.cron_poll_interval.to_i
    end
    Sidekiq::Cron::Job.create(name: 'inclamo_sla_check_job', cron: Inclamo::Sla.check_cron(seconds),
                              class: 'Inclamo::SlaCheckJob', queue: 'scheduled_jobs')
    # Accounts that lack a ready team queue or saved reply get them (Inclamo::Presets).
    Sidekiq::Cron::Job.create(name: 'inclamo_presets_repair_job', cron: '*/10 * * * *',
                              class: 'Inclamo::PresetsRepairJob', queue: 'scheduled_jobs')
    # Owned support: outbox recovery, public event reconciliation, notification retry.
    Sidekiq::Cron::Job.create(name: 'inclamo_support_dispatch', cron: '* * * * *',
                              class: 'Inclamo::Support::DispatchJob', queue: 'scheduled_jobs')
    # Records of provisioning attempts older than 90 days are removed once a day.
    Sidekiq::Cron::Job.create(name: 'inclamo_provisioning_events_cleanup_job', cron: '40 3 * * *',
                              class: 'Inclamo::ProvisioningEventsCleanupJob', queue: 'scheduled_jobs')
    # Stores' erasures that have come due are carried out once a day (Inclamo::ErasureCheckJob).
    Sidekiq::Cron::Job.create(name: 'inclamo_erasure_check_job', cron: Inclamo::Erasure.check_cron,
                              class: 'Inclamo::ErasureCheckJob', queue: 'scheduled_jobs')
    # TikTok Shop (docs/tiktok-shop-channel.md): messages the webhook missed,
    # access tokens that run out soon, the shops' products. Each does nothing
    # on an installation without the TikTok Shop app.
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_shop_reconcile_job', cron: '*/10 * * * *',
                              class: 'Inclamo::TiktokShop::ReconcileJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_shop_token_refresh_job', cron: '15 * * * *',
                              class: 'Inclamo::TiktokShop::TokenRefreshJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_shop_catalog_sync_job', cron: '30 2 * * *',
                              class: 'Inclamo::TiktokShop::CatalogSyncJob', queue: 'scheduled_jobs')
    # Comments (docs/social-comments.md): the connected Pages' accounts and
    # subscriptions, and the polls beside the webhooks. Each does nothing for a
    # platform that is off.
    Sidekiq::Cron::Job.create(name: 'inclamo_comments_connections_job', cron: '*/5 * * * *',
                              class: 'Inclamo::Comments::SyncConnectionsJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_comments_poll_job', cron: '2-59/5 * * * *',
                              class: 'Inclamo::Comments::PollJob', queue: 'scheduled_jobs')
    # The AI agent in the comments: turns it never finished, replies that wait.
    Sidekiq::Cron::Job.create(name: 'inclamo_comments_agent_job', cron: '* * * * *',
                              class: 'Inclamo::Comments::Agent::SettleJob', queue: 'scheduled_jobs')
    # Comments under TikTok videos: access tokens that run out soon, the address of
    # TikTok's events, replies TikTok took and does not show.
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_comments_token_job', cron: '*/30 * * * *',
                              class: 'Inclamo::Comments::Tiktok::TokenRefreshJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_comments_webhook_job', cron: '20 * * * *',
                              class: 'Inclamo::Comments::Tiktok::WebhookJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_comments_replies_job', cron: '4-59/5 * * * *',
                              class: 'Inclamo::Comments::Tiktok::SuppressedRepliesJob', queue: 'scheduled_jobs')
    # Pages whose subscription to comments at Meta is not known to be right
    # (docs/meta-comments.md), once an hour.
    Sidekiq::Cron::Job.create(name: 'inclamo_meta_subscription_repair_job', cron: '25 * * * *',
                              class: 'Inclamo::Meta::SubscriptionRepairJob', queue: 'scheduled_jobs')
  end
end

# Factories of the overlay's specs.
if Rails.env.test? && defined?(FactoryBot)
  factories = overlay_root.join('spec/factories')
  FactoryBot.definition_file_paths |= [factories.to_s] if factories.exist?
end
