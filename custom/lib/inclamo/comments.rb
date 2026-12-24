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
  # Off by default for the whole installation. A platform that is off has no menu
  # entry and no polls, and its direct messages are untouched. Who may have a
  # Page's or an Instagram account's comments, what Meta must allow for them, the
  # sign-in, the Page's subscription and the setup itself are Inclamo::Meta's
  # (capability meta-comment-access): the section receives what was set up there.
  module Comments
    FACEBOOK = 'facebook'
    INSTAGRAM = 'instagram'
    TIKTOK = 'tiktok'
    PLATFORMS = [FACEBOOK, INSTAGRAM, TIKTOK].freeze

    # TikTok's switch: `true` or `1` turns it on. Facebook and Instagram have none
    # beside the list of accounts that may set comments up
    # (Meta::Comments::ACCOUNTS_VARIABLE).
    TIKTOK_SWITCH = 'INCLAMO_COMMENTS_TIKTOK'
    # The accounts that may have TikTok's comments: ids separated by commas, or `*`.
    TIKTOK_ACCOUNTS_VARIABLE = 'INCLAMO_COMMENTS_TRIAL_ACCOUNTS'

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
      # the platform's app and its secret they stay off whatever else is set:
      # the library that takes Messenger's webhooks accepts unsigned events then.
      def enabled?(platform)
        case platform.to_s
        when TIKTOK then %w[1 true].include?(ENV.fetch(TIKTOK_SWITCH, '').strip.downcase) && Tiktok.configured?
        when FACEBOOK, INSTAGRAM then Meta::Comments.any_offered? && Meta::Comments.receiver_ready? && Meta.app_token.present?
        else false
        end
      end

      # The platforms that are on.
      def platforms
        PLATFORMS.select { |platform| enabled?(platform) }
      end

      # The ids of the accounts that may have the platform's comments, or :all.
      def accounts_of(platform)
        listed = platform.to_s == TIKTOK ? ENV.fetch(TIKTOK_ACCOUNTS_VARIABLE, '').split(',').map(&:strip) : Meta::Comments.offered
        listed.include?('*') ? :all : listed.filter_map { |id| Integer(id, 10, exception: false) }
      end

      def offered_to?(account_id, platform)
        return false unless enabled?(platform)

        accounts = accounts_of(platform)
        accounts == :all || accounts.include?(account_id)
      end

      # The platforms the section has for the account; it is there with one of them.
      def platforms_for(account_id)
        PLATFORMS.select { |platform| offered_to?(account_id, platform) }
      end

      # A NotAllowed as every call of the section answers it.
      def refusal_body(refused)
        { error: refused.code, message: I18n.t("inclamo.comments.errors.#{refused.code}"), reason: refused.reason }.compact
      end
    end
  end
end
