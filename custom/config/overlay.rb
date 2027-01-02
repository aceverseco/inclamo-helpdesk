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
# The token of a one-time entry address and the secret of the link in a sign-up
# letter or an invitation are taken out of the path before the request log sees
# them (InclamoSecretPath).
secret_path = overlay_lib.join('inclamo_secret_path.rb')
loader.ignore(secret_path.to_s)
require secret_path
Rails.application.config.middleware.insert_before(0, InclamoSecretPath)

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
  # A new user over the account's limit is refused with the plan's text in
  # place of Chatwoot's (Inclamo::UserLimit::RefusalText).
  AgentBuilder::LimitExceededError.prepend(Inclamo::UserLimit::RefusalText)
  CustomExceptions::Account::EmailLimitExceeded.prepend(Inclamo::AccountLetters::RefusalText)
  # The letters of an account to people outside it count when they go, and the
  # notices to its own go to those who confirmed their address
  # (Inclamo::AccountLetters). The notice of a deleted account is the operator's
  # and is neither.
  [ConversationReplyMailer, PortalInstructionsMailer].each { |mailer| mailer.prepend(Inclamo::AccountLetters::Receivers) }
  [AdministratorNotifications::AccountNotificationMailer, AdministratorNotifications::ChannelNotificationsMailer,
   AdministratorNotifications::IntegrationsNotificationMailer, TeamNotifications::AutomationNotificationMailer,
   AgentNotifications::ConversationNotificationsMailer].each { |mailer| mailer.prepend(Inclamo::AccountLetters::ConfirmedPeople) }
  ConversationReplyMailer.prepend(Inclamo::AccountLetters::Sender)
  Api::V1::Widget::ConversationsController.prepend(Inclamo::AccountLetters::VisitorTranscripts)
  [Api::V1::Widget::ConversationsController, Api::V1::Widget::MessagesController].each do |controller|
    controller.prepend(Inclamo::AccountLetters::OneNetwork::Writes)
  end
  User.prepend(Inclamo::AccountLetters::Confirmations)
  # Chatwoot's job that takes a person who left an account out of its inboxes,
  # teams and conversations is queued once the leaving is committed. Queued
  # inside a transaction that is then undone (Inclamo::Provisioning::Claim), it
  # would do so to somebody who never left.
  Agents::DestroyJob.enqueue_after_transaction_commit = :always
  # A request that began with a sign-in Claim replaced changes nothing of the
  # user after it and shows nothing (Inclamo::Provisioning::Claim).
  User.include(Inclamo::Provisioning::Claim::Holder)
  [User, AccessToken, NotificationSubscription].each { |model| model.include(Inclamo::Provisioning::Claim::Guard) }
  [ApplicationController, Api::V1::Accounts::Conversations::DirectUploadsController].each do |controller|
    controller.include(Inclamo::Provisioning::Claim::AnswerGuard)
  end
  AccessTokenAuthHelper.prepend(Inclamo::Provisioning::Claim::KeyGuard)
  RoomChannel.prepend(Inclamo::Provisioning::Claim::ChannelGuard)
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
  [DashboardController, WidgetsController, Survey::ResponsesController].each { |controller| controller.prepend(Inclamo::Brand::NameOnPages) }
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
# A website visitor's request for a voice session: the page and the time zone
# (Api::V1::Widget::Inclamo::VoiceSessionsController). Whole names only.
Rails.application.config.filter_parameters |= [/\Apage_origin\z/, /\Atime_zone\z/]
# TikTok Shop: the seller's tokens and authorization code (the callback's
# `code` is hidden above, its single-use `state` here, as a whole name), the
# app's secret, and the content of a buyer's message in TikTok's webhook.
Rails.application.config.filter_parameters |= [:refresh_token, :auth_code, :app_secret, 'data.content', /\Astate\z/]
# Google's answer to a sign-in (Inclamo::GoogleSignIn): its `code` and `state`
# are hidden above, the person's Workspace here, as a whole name.
Rails.application.config.filter_parameters |= [/\Ahd\z/]
# The sign-up page (Inclamo::WebsiteSignUp): the website, the e-mail and the name
# a person gives, and the captcha's answer, which its script sends under two
# names. The secret of a letter's link and the password sent with it are hidden
# by Chatwoot's own names (`secret`, `password`).
Rails.application.config.filter_parameters |= ['sign_up.website', 'sign_up.email', 'sign_up.name', /\A(?:h-captcha|g-recaptcha)-response\z/]
# The page of an invitation asks a new person for the same.
Rails.application.config.filter_parameters |= ['invitation.email', 'invitation.name']
# Marketplaces: the key of a shop, whatever fields the platform's form has. The
# whole name hides everything under it. A sign-in's `code` and `state` are
# hidden above; the last name is the cookie its state is bound to.
Rails.application.config.filter_parameters |= [/\Acredentials\z/, /\Ainclamo_marketplaces_sign_in\z/]
# The pages of a website the store app hands over (docs/app-website-account.md):
# their texts, those it left out, and which site it is. Whole names only.
Rails.application.config.filter_parameters |= [/\Apages\z/, /\Aleft_out\z/, /\Asite_url\z/, /\Aleads_to\z/]
# What Meta's webhook says of a comment under a post: its text and its author.
Rails.application.config.filter_parameters |= ['changes.value']

# WhatsApp: the two-step PIN Chatwoot sets when it registers a number. The token
# and the app secret are hidden by the names above.
Rails.application.config.filter_parameters |= [:verification_pin, :api_key]

# What those names hide in the request log is hidden in the reports to Sentry
# too (Inclamo::ReportedRequest). Chatwoot loads Sentry only where SENTRY_DSN is
# set.
Rails.application.config.to_prepare do
  Inclamo::ReportedRequest.install if defined?(Sentry)
end

# The limits of those calls are Rack::Attack rules, added once Chatwoot's own
# are in place (Inclamo::Provisioning::Limits).
Rails.application.config.after_initialize { Inclamo::Provisioning::Limits.install }
# A staff member's entry has limits of its own, after those
# (Inclamo::Provisioning::EntryLimits).
Rails.application.config.after_initialize { Inclamo::Provisioning::EntryLimits.install }
# The website widget's requests for a voice session have one of their own
# (Inclamo::WebsiteWidget::VoiceLimit).
Rails.application.config.after_initialize { Inclamo::WebsiteWidget::VoiceLimit.install }
# Chatwoot's own for the transcripts visitors ask for counts a visitor's network
# (Inclamo::AccountLetters::VisitorTranscripts).
Rails.application.config.after_initialize { Inclamo::AccountLetters::VisitorTranscripts.install }
# So do attempts to come in with Google (Inclamo::GoogleSignIn::Limits). A
# Google client of which only one value is set is named in the log at start.
Rails.application.config.after_initialize do
  Inclamo::GoogleSignIn::Limits.install
  Inclamo::GoogleSignIn.warn_of_half_a_client
end
# And attempts to make an account (Inclamo::WebsiteSignUp::Limits). A sign-up
# the operator switched on while something it needs is missing is named too, and
# so is a missing number of the free AI when either of the two was set.
Rails.application.config.after_initialize do
  Inclamo::WebsiteSignUp::Limits.install
  Inclamo::WebsiteSignUp.warn_when_it_stays_closed
  Inclamo::WebsiteSignUp.warn_of_half_an_allowance
end

# Deliveries to the AI service are recorded (Inclamo::Ai::DeliveryRecorder).
# Chatwoot's webhook sender has no extension hook, so it is prepended here,
# again after every code reload.
Rails.application.config.to_prepare do
  Webhooks::Trigger.prepend(Inclamo::Ai::DeliveryRecorder) unless Webhooks::Trigger.ancestors.include?(Inclamo::Ai::DeliveryRecorder)
end

# The unavailable message is known by a mark, for it is sent once a day in a
# website chat the AI agent had (Inclamo::WebsiteWidget::UnavailableMessage).
Rails.application.config.to_prepare do
  MessageTemplates::Template::OutOfOffice.prepend(Inclamo::WebsiteWidget::UnavailableMessage::Marked)
end

# A reply in an external channel's inbox goes to its platform (TikTok Shop, a
# marketplace), not out by email as Chatwoot sends an API inbox's
# (Inclamo::ExternalChannels::SendReplyRouting). The job has no extension
# hook, so it is prepended here, again after every code reload.
Rails.application.config.to_prepare do
  SendReplyJob.prepend(Inclamo::ExternalChannels::SendReplyRouting) unless SendReplyJob.ancestors.include?(Inclamo::ExternalChannels::SendReplyRouting)
end

# The satisfaction survey and the account's text at automatic resolution are not
# made where an external channel's platform does not let them through
# (Inclamo::ExternalChannels::AutomaticTexts). Neither service has an extension
# hook; prepended again after every reload.
Rails.application.config.to_prepare do
  CsatSurveyService.prepend(Inclamo::ExternalChannels::AutomaticTexts::Survey)
  MessageTemplates::Template::AutoResolve.prepend(Inclamo::ExternalChannels::AutomaticTexts::AutoResolve)
end

# An answer the shop gave on the platform itself is read after it was given:
# reports count it from the buyer's message
# (Inclamo::ExternalChannels::AnswerTimes). The listener has no extension hook;
# prepended again after every reload.
Rails.application.config.to_prepare do
  ReportingEventListener.prepend(Inclamo::ExternalChannels::AnswerTimes)
end

# The dashboard's page says whether this installation has a TikTok Shop app
# (Inclamo::TiktokShop::DashboardConfig). Prepended again after every reload.
Rails.application.config.to_prepare do
  DashboardController.prepend(Inclamo::TiktokShop::DashboardConfig)
end

# The login page offers to sign in with Google where the operator set it up
# (Inclamo::GoogleSignIn::DashboardConfig). Prepended again after every reload.
Rails.application.config.to_prepare do
  DashboardController.prepend(Inclamo::GoogleSignIn::DashboardConfig)
end

# Chatwoot's letters for a new password and a new e-mail address, in the person's
# language where the overlay has them in it (Inclamo::DeviseLetters). Devise's
# mailer has no extension hook; prepended again after every reload, and before
# ChangedAddress::Letter, which has to come first when a letter is made.
Rails.application.config.to_prepare do
  Devise::Mailer.prepend(Inclamo::DeviseLetters)
end

# On a hosted installation a person's new e-mail address is theirs once they open
# its letter where they are signed in (Inclamo::ChangedAddress). None of these
# has an extension hook that can replace a method; prepended again after every
# reload.
Rails.application.config.to_prepare do
  User.prepend(Inclamo::ChangedAddress::Holder)
  Api::V1::ProfilesController.prepend(Inclamo::ChangedAddress::Profile)
  DeviseOverrides::ConfirmationsController.prepend(Inclamo::ChangedAddress::Link)
  Devise::Mailer.prepend(Inclamo::ChangedAddress::Letter)
  SuperAdmin::UsersController.prepend(Inclamo::ChangedAddress::ByOperator)
end

# On a hosted installation Chatwoot's own registration is closed, whatever its
# setting says (Inclamo::ClosedRegistration), and the login page links to our
# sign-up page while that is open (Inclamo::WebsiteSignUp::LoginPageConfig).
# None of these has an extension hook; prepended again after every reload.
Rails.application.config.to_prepare do
  GlobalConfigService.singleton_class.prepend(Inclamo::ClosedRegistration::Setting)
  Api::V1::AccountsController.prepend(Inclamo::ClosedRegistration::Form)
  DeviseOverrides::OmniauthCallbacksController.prepend(Inclamo::ClosedRegistration::Google)
  DeviseTokenAuth::RegistrationsController.prepend(Inclamo::ClosedRegistration::Library)
  DashboardController.prepend(Inclamo::WebsiteSignUp::LoginPageConfig)
end

# Chatwoot looks a new user's picture up in a job that is given their email and
# a second one that is given a digest of it, and ActiveJob writes a job's
# arguments to the log. Neither is there, and Gravatar is asked nothing about
# people who signed up on the website (Inclamo::QuietGravatar). Queued for a user
# whose making was undone after all (a sign-up on a day whose accounts are made),
# the first would find nobody and write its arguments itself, so it is queued
# once there is a user. Prepended again after every reload.
Rails.application.config.to_prepare do
  Avatar::AvatarFromGravatarJob.log_arguments = false
  Avatar::AvatarFromGravatarJob.enqueue_after_transaction_commit = :always
  Avatar::AvatarFromGravatarJob.prepend(Inclamo::QuietGravatar::Lookup)
  Avatar::AvatarFromUrlJob.log_arguments = false
  Avatar::AvatarFromUrlJob.prepend(Inclamo::QuietGravatar::Fetch)
end

# Who is let into a help center from outside (Inclamo::HelpCenterDoor): its public
# pages, by its address here and by a domain of its own, and the chat that names
# it. None of these has an extension hook of its own; added again after every reload.
Rails.application.config.to_prepare do
  Public::Api::V1::Portals::BaseController.include(Inclamo::HelpCenterDoor::Pages)
  DashboardController.prepend(Inclamo::HelpCenterDoor::OnItsDomain)
  [WidgetsController, Api::V1::Widget::ConfigsController].each { |controller| controller.prepend(Inclamo::HelpCenterDoor::Widget) }
end

# The language of a code block in articles and messages (Inclamo::CodeLanguage).
# Neither renderer has an extension hook; prepended again after every reload.
Rails.application.config.to_prepare do
  [CustomMarkdownRenderer, BaseMarkdownRenderer].each { |renderer| renderer.prepend(Inclamo::CodeLanguage) }
end

# A deleted user's mailbox is forgotten where their website account is recorded,
# and their address where somebody invites them.
Rails.application.config.to_prepare do
  User.include(Inclamo::WebsiteAccount::Owner)
  User.include(Inclamo::Invitation::Addressee)
end

# The dashboard's page says whether the settings menu has the marketplaces
# (Inclamo::Marketplaces::DashboardConfig). Prepended again after every reload.
Rails.application.config.to_prepare do
  DashboardController.prepend(Inclamo::Marketplaces::DashboardConfig)
end
# Read once at the start, so that a platform named in INCLAMO_MARKETPLACES that
# cannot be offered, or in INCLAMO_MARKETPLACE_PUBLIC without public texts, is in
# the log before anybody looks for it.
Rails.application.config.after_initialize do
  Inclamo::Marketplaces.offered
  Inclamo::Marketplaces.public_platforms
end

# Comments under posts and Reels: the dashboard's page says whether this
# installation offers them (Inclamo::Meta::DashboardConfig), and the one
# subscription a Page has at Meta stays right when Chatwoot writes it
# (Inclamo::Meta::ConnectedPage). Prepended again after every reload.
Rails.application.config.to_prepare do
  DashboardController.prepend(Inclamo::Meta::DashboardConfig)
  Channel::FacebookPage.prepend(Inclamo::Meta::ConnectedPage)
end

# The comments among what Meta delivers to the two addresses of its private
# messages (Inclamo::Meta::CommentEvents). The facebook-messenger library is
# not reloaded with the code, so its server keeps the first module it was
# given: a second one would take every comment twice.
Rails.application.config.to_prepare do
  server = Facebook::Messenger::Server
  server.prepend(Inclamo::Meta::FacebookCommentHook) if server.ancestors.none? { |one| one.name == 'Inclamo::Meta::FacebookCommentHook' }
  Webhooks::InstagramController.prepend(Inclamo::Meta::InstagramCommentHook)
end

# Replies to Messenger, and to Instagram through a Page, after the ordinary 24
# hours (Inclamo::Meta::LateReplies). None of these classes has an extension
# hook that can replace a method, so they are prepended here, again after
# every reload.
Rails.application.config.to_prepare do
  late = Inclamo::Meta::LateReplies
  Api::V1::Accounts::Conversations::MessagesController.prepend(late::Request)
  Api::V1::Accounts::ConversationsController.prepend(late::NewConversation)
  Messages::MessageBuilder.prepend(late::Building)
  Facebook::SendOnFacebookService.prepend(late::Sending)
  Instagram::Messenger::SendOnInstagramService.prepend(late::Sending)
  Conversation.prepend(late::Composer)
  Conversations::MessageWindowService.prepend(late::Automatic)
  CsatSurveyService.prepend(late::AutomaticMessage)
  MessageTemplates::Template::AutoResolve.prepend(late::AutomaticMessage)
end

# WhatsApp Cloud API numbers (Inclamo::WhatsappCloud): events only with Meta's
# signature, the app secret asked for and proved when a number is connected,
# numbers of the WhatsApp Business app, Embedded Signup and campaigns refused,
# Meta's reasons on the health page, and no secret in what a refused request
# leaves behind. These classes have no extension hook of their own; prepended again
# after every reload.
Rails.application.config.to_prepare do
  Webhooks::WhatsappController.prepend(Inclamo::WhatsappCloud::SignedEvents)
  Webhooks::WhatsappEventsJob.prepend(Inclamo::WhatsappCloud::Coexistence::IgnoredEchoes)
  Whatsapp::WebhookSetupService.prepend(Inclamo::WhatsappCloud::Coexistence::Subscription)
  Api::V1::Accounts::Whatsapp::ManualSetupController.prepend(Inclamo::WhatsappCloud::ManualSetup::Controller)
  Whatsapp::ManualSetupValidationService.prepend(Inclamo::WhatsappCloud::ManualSetup::Validation)
  Whatsapp::ManualSetupService.prepend(Inclamo::WhatsappCloud::ManualSetup::Service)
  Api::V1::Accounts::Whatsapp::AuthorizationsController.prepend(Inclamo::WhatsappCloud::EmbeddedSignup::Guard)
  Whatsapp::ChannelCreationService.prepend(Inclamo::WhatsappCloud::EmbeddedSignup::ChannelCreation)
  DashboardController.prepend(Inclamo::WhatsappCloud::EmbeddedSignup::DashboardConfig)
  Campaign.prepend(Inclamo::WhatsappCloud::Campaigns::Guard)
  DashboardController.prepend(Inclamo::WhatsappCloud::Campaigns::DashboardConfig)
  Whatsapp::HealthService.prepend(Inclamo::WhatsappCloud::Health)
  Whatsapp::HealthService.prepend(Inclamo::WhatsappCloud::SafeErrors::HealthReader)
  Whatsapp::BusinessProfileService.prepend(Inclamo::WhatsappCloud::SafeErrors::ProfileReader)
  Whatsapp::FacebookApiClient.prepend(Inclamo::WhatsappCloud::SafeErrors::GraphClient)
  Whatsapp::Providers::WhatsappCloudService.prepend(Inclamo::WhatsappCloud::SafeErrors::ProviderCheck)
end

# In the end-to-end environment the services with Meta's address in their code
# ask the stand-in Meta (Inclamo::WhatsappCloud::GraphAddress).
Rails.application.config.to_prepare { Inclamo::WhatsappCloud::GraphAddress.install }

# Sending to WhatsApp (Inclamo::WhatsappCloud): a template is checked before it
# goes out (Custom::Whatsapp::SendOnWhatsappService), a message without an
# answer is failed and not sent again by itself, the values of a template's
# buttons stand at the places of their buttons, and the log of a file that was
# not handed over holds no secret. Prepended again after every reload.
Rails.application.config.to_prepare do
  Whatsapp::TemplateParameterConverterService.prepend(Inclamo::WhatsappCloud::ButtonValues)
  Whatsapp::SendOnWhatsappService.prepend(Custom::Whatsapp::SendOnWhatsappService)
  Whatsapp::Providers::WhatsappCloudService.prepend(Inclamo::WhatsappCloud::NoAnswer)
  Whatsapp::Providers::Whatsapp360DialogService.prepend(Inclamo::WhatsappCloud::NoAnswer)
  Whatsapp::Providers::WhatsappCloudContactInfoRequestService.prepend(Inclamo::WhatsappCloud::NoAnswer::ContactInfo)
  Whatsapp::MediaUploadService.prepend(Inclamo::WhatsappCloud::SafeUploadLog)
end

# The satisfaction survey's template in WhatsApp: only an administrator makes
# one, the one in use stays until the new one is made
# (Inclamo::WhatsappCloud::SurveyTemplate), and a refusal of Meta's holds no
# secret. Prepended again after every reload.
Rails.application.config.to_prepare do
  Whatsapp::CsatTemplateService.prepend(Inclamo::WhatsappCloud::SafeErrors::SurveyTemplates)
  CsatTemplateManagementService.prepend(Inclamo::WhatsappCloud::SurveyTemplate::Replacement)
  Api::V1::Accounts::InboxCsatTemplatesController.prepend(Inclamo::WhatsappCloud::SurveyTemplate::Guard)
end

# Chatwoot's public inbox API serves nothing of an external channel's inbox: a
# buyer's contact is named there by the platform's buyer id, which is not a
# secret (Inclamo::ExternalChannels::PublicInboxGuard). Prepended again after
# every reload.
Rails.application.config.to_prepare do
  unless Public::Api::V1::InboxesController.ancestors.include?(Inclamo::ExternalChannels::PublicInboxGuard)
    Public::Api::V1::InboxesController.prepend(Inclamo::ExternalChannels::PublicInboxGuard)
  end
end

# Locales of the overlay's backend messages, after Chatwoot's own: a text we give
# under a name of theirs is the one people read.
Rails.application.config.i18n.load_path += Dir[overlay_root.join('config/locales/**/*.yml').to_s]

# The overlay's tables are created by its own migrations (see
# Inclamo::Overlay::Migrations), so they stay out of Chatwoot's schema dump.
ActiveRecord::SchemaDumper.ignore_tables |= [/\Ainclamo_/]

# The periodic check for missed SLA targets (design D4 of sla-timers), next to
# Chatwoot's own schedule. sidekiq-cron looks for due jobs every 30 seconds, so
# a shorter interval (the end-to-end stacks use a few seconds) shortens that too.
if defined?(Sidekiq::Cron::Job)
  Rails.application.reloader.to_prepare do
    next unless Sidekiq.server?

    seconds = [Inclamo::Sla.check_seconds, Inclamo::Marketplaces::Pace.dispatch_seconds].min
    Sidekiq::Cron.configure do |config|
      config.cron_poll_interval = seconds if seconds < config.cron_poll_interval.to_i
    end
    Sidekiq::Cron::Job.create(name: 'inclamo_sla_check_job', cron: Inclamo::Sla.check_cron,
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
    # The store app is told of the website accounts it does not know as they
    # are (docs/app-website-account.md), every minute.
    Sidekiq::Cron::Job.create(name: 'inclamo_website_account_notices_job', cron: Inclamo::WebsiteAccountNotices.check_cron,
                              class: 'Inclamo::WebsiteAccountNoticesJob', queue: 'scheduled_jobs')
    # Stores' erasures that have come due are carried out once a day (Inclamo::ErasureCheckJob).
    Sidekiq::Cron::Job.create(name: 'inclamo_erasure_check_job', cron: Inclamo::Erasure.check_cron,
                              class: 'Inclamo::ErasureCheckJob', queue: 'scheduled_jobs')
    # Storefront inboxes follow their stores' primary domains, once a day
    # (docs/app-provisioning-setup.md).
    Sidekiq::Cron::Job.create(name: 'inclamo_storefront_address_job', cron: '20 5 * * *',
                              class: 'Inclamo::StorefrontAddressJob', queue: 'scheduled_jobs')
    # TikTok Shop (docs/tiktok-shop-channel.md): messages the webhook missed,
    # access tokens that run out soon, the shops' products. Each does nothing
    # on an installation without the TikTok Shop app.
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_shop_reconcile_job', cron: '*/10 * * * *',
                              class: 'Inclamo::TiktokShop::ReconcileJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_shop_token_refresh_job', cron: '15 * * * *',
                              class: 'Inclamo::TiktokShop::TokenRefreshJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_tiktok_shop_catalog_sync_job', cron: '30 2 * * *',
                              class: 'Inclamo::TiktokShop::CatalogSyncJob', queue: 'scheduled_jobs')
    # Shops on marketplaces are read by asking (docs/marketplaces.md): their
    # lists that are due are handed out every 30 seconds.
    Sidekiq::Cron::Job.create(name: 'inclamo_marketplace_dispatch_job', cron: Inclamo::Marketplaces::Pace.dispatch_cron,
                              class: 'Inclamo::Marketplaces::DispatchJob', queue: 'scheduled_jobs')
    # Pages whose subscription to comments at Meta is not known to be right
    # (docs/meta-comments.md), once an hour.
    Sidekiq::Cron::Job.create(name: 'inclamo_meta_subscription_repair_job', cron: '25 * * * *',
                              class: 'Inclamo::Meta::SubscriptionRepairJob', queue: 'scheduled_jobs')
    # New comments under posts, every two minutes, and Meta's notices of
    # comments older than a week, removed once a day.
    Sidekiq::Cron::Job.create(name: 'inclamo_meta_comment_refresh_job', cron: '*/2 * * * *',
                              class: 'Inclamo::Meta::CommentRefreshAllJob', queue: 'scheduled_jobs')
    Sidekiq::Cron::Job.create(name: 'inclamo_meta_comment_event_cleanup_job', cron: '50 3 * * *',
                              class: 'Inclamo::Meta::CommentEventCleanupJob', queue: 'scheduled_jobs')
    # The AI's work on comments: what was left unanswered, unsent or unasked.
    Sidekiq::Cron::Job.create(name: 'inclamo_meta_comment_turns_job', cron: '* * * * *',
                              class: 'Inclamo::Meta::CommentTurnsJob', queue: 'scheduled_jobs')
  end
end

# Factories of the overlay's specs.
if Rails.env.test? && defined?(FactoryBot)
  factories = overlay_root.join('spec/factories')
  FactoryBot.definition_file_paths |= [factories.to_s] if factories.exist?
end
