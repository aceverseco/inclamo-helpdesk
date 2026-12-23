# frozen_string_literal: true

module Inclamo
  # Comments under a store's Facebook, Instagram and TikTok posts as a section of the
  # helpdesk (capability social-comments, docs/social-comments.md). Each
  # connected account of a platform has one inbox for its comments
  # (Inclamo::CommentAccount), and each commenter one conversation per post.
  # What is said of Meta here is true of its two platforms; TikTok has an app and
  # an authorization of its own (Tiktok).
  #
  # Where a comment's ids live in Chatwoot is said in one place, Mapping. The
  # calls to Meta go through Client; what a platform can do and its limits are
  # said by Platform.
  #
  # Off by default, per platform, for the whole installation. A platform
  # switched off has no menu entry, no subscription to comments and no polls,
  # and the platform's direct messages are untouched.
  module Comments
    FACEBOOK = 'facebook'
    INSTAGRAM = 'instagram'
    TIKTOK = 'tiktok'
    PLATFORMS = [FACEBOOK, INSTAGRAM, TIKTOK].freeze

    # The installation's switch of each platform: `true` or `1` turns it on.
    SWITCHES = { FACEBOOK => 'INCLAMO_COMMENTS_FACEBOOK', INSTAGRAM => 'INCLAMO_COMMENTS_INSTAGRAM', TIKTOK => 'INCLAMO_COMMENTS_TIKTOK' }.freeze
    # The accounts that may use the section and are asked Meta's permissions for
    # comments: account ids separated by commas, or `*` for every account once
    # Meta granted the permissions to the installation's app.
    TRIAL_ACCOUNTS_VARIABLE = 'INCLAMO_COMMENTS_TRIAL_ACCOUNTS'

    # What Meta asks for reading and answering comments, beside the permissions
    # of direct messages.
    PERMISSIONS = {
      FACEBOOK => %w[pages_read_user_content pages_manage_engagement],
      INSTAGRAM => %w[instagram_manage_comments instagram_manage_engagement]
    }.freeze

    GRAPH_BASE_URL = 'https://graph.facebook.com'

    # An action the helpdesk or the platform does not allow, said to the person
    # who asked: `code` is a key of inclamo.comments.errors, `reason` the
    # platform's own words when it refused.
    class NotAllowed < StandardError
      attr_reader :code, :reason, :http_status

      # The refusal for the client's error: 502 `outcome_unknown` when the
      # platform may have acted, else 422 with the platform's own words.
      def self.of(error)
        return new(:outcome_unknown, http_status: :bad_gateway) if error.outcome_unknown?

        new(error.refusal || code_of(error), reason: error.reason)
      end

      def self.code_of(error)
        case error
        when Error::NotConfigured then :page_not_connected
        when Error::Unauthorized then :page_sign_in
        when Error::PermissionMissing then :permission_missing
        when Error::Throttled then :platform_busy
        when Error::Unreachable then :platform_unreachable
        else :platform_refused
        end
      end
      private_class_method :code_of

      def initialize(code, reason: nil, http_status: :unprocessable_entity)
        super(code.to_s)
        @code = code.to_s
        @reason = reason
        @http_status = http_status
      end
    end

    class << self
      # Whether comments of the platform are on for the installation. Without
      # the platform's app and its secret they stay off whatever the switch says:
      # the library that takes Messenger's webhooks accepts unsigned events then.
      def enabled?(platform)
        name = SWITCHES[platform.to_s]
        name.present? && %w[1 true].include?(env(name)&.downcase) && app_for?(platform)
      end

      # The platforms that are on.
      def platforms
        PLATFORMS.select { |platform| enabled?(platform) }
      end

      # The ids of TRIAL_ACCOUNTS_VARIABLE, or :all.
      def trial_accounts
        value = env(TRIAL_ACCOUNTS_VARIABLE)
        return :all if value == '*'

        value.to_s.split(',').filter_map { |id| Integer(id.strip, 10, exception: false) }
      end

      # Whether the section is offered to the account at all.
      def listed?(account_id)
        accounts = trial_accounts
        accounts == :all || accounts.include?(account_id)
      end

      def offered_to?(account_id, platform)
        enabled?(platform) && listed?(account_id)
      end

      # Meta's permissions to ask for when the account connects a Page, beside
      # those of direct messages: none for an account outside the list.
      def permissions_for(account_id)
        return [] unless listed?(account_id)

        platforms.flat_map { |platform| PERMISSIONS.fetch(platform, []) }
      end

      # Meta's app and the version of its Graph API, as Chatwoot has them.
      def app_id
        GlobalConfigService.load('FB_APP_ID', '').presence
      end

      def app_secret
        GlobalConfigService.load('FB_APP_SECRET', '').presence
      end

      def graph_version
        GlobalConfigService.load('FACEBOOK_API_VERSION', 'v18.0').presence || 'v18.0'
      end

      # Where Meta is called. In the end-to-end environment a stand-in the tests
      # control may take its place; both variables must be set.
      def graph_base_url
        value = env('INCLAMO_META_GRAPH_URL')
        value && ENV['INCLAMO_E2E'] == '1' ? value : GRAPH_BASE_URL
      end

      # A NotAllowed as every call of the section answers it.
      def refusal_body(refused)
        { error: refused.code, message: I18n.t("inclamo.comments.errors.#{refused.code}"), reason: refused.reason }.compact
      end

      private

      def app_for?(platform)
        platform.to_s == TIKTOK ? Tiktok.configured? : app_id.present? && app_secret.present?
      end

      def env(name)
        ENV.fetch(name, '').strip.presence
      end
    end
  end
end
