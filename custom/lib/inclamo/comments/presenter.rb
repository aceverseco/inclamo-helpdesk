# frozen_string_literal: true

module Inclamo
  module Comments
    # The records of the section as its calls answer them, in one shape wherever
    # they appear (custom/swagger/inclamo.yml: CommentAccount, CommentPost,
    # Comment, CommentAction). No answer carries a token.
    module Presenter
      # A Page's subscription is kept by its setup (Inclamo::MetaCommentSource),
      # which has words of its own for how it stands and what is wrong with it.
      SUBSCRIPTIONS = { 'active' => Inclamo::CommentAccount::SUBSCRIBED, 'failed' => Inclamo::CommentAccount::SUBSCRIPTION_REFUSED }.freeze
      SUBSCRIPTION_ERRORS = {
        Meta::Error::RECONNECT => 'page_sign_in', Meta::Error::PERMISSION => 'permission_missing',
        Meta::Error::RATE_LIMITED => 'platform_busy', Meta::Error::UNAVAILABLE => 'platform_unreachable'
      }.freeze

      module_function

      def account(record)
        {
          id: record.id, platform: record.platform, external_id: record.external_id, name: record.name,
          inbox_id: record.inbox_id, inbox_name: record.inbox&.name,
          direct_inbox_id: record.direct_inbox_id, direct_inbox_name: record.direct_inbox&.name,
          enabled: record.enabled, receiving: record.receiving?, stopped_reason: record.stopped_reason,
          **subscription(record),
          comments_read_at: record.comments_read_at, unread_since: record.unread_since, read_error: record.read_error,
          dropped_events: record.dropped_events, where_to_buy: record.where_to_buy
        }
      end

      def subscription(record)
        setup = record.setup
        return record.slice(:subscription, :subscription_error).symbolize_keys unless setup

        { subscription: SUBSCRIPTIONS[setup.subscription_status], subscription_error: SUBSCRIPTION_ERRORS[setup.subscription_problem] }
      end

      # `counts` is the caller's: a list counts many posts in one query. So is
      # `bindings`, the Meta::BindingPresenter that asked the store about all of
      # their products together.
      def post(record, bindings:, counts: nil)
        {
          id: record.id, platform: record.platform, comment_account_id: record.comment_account_id, external_id: record.external_id,
          ad: record.ad, caption: record.caption, media_type: record.media_type, permalink: record.permalink, preview_url: record.preview_url,
          posted_at: record.posted_at, active_at: record.active_at, binding: bindings.call(record.bound),
          suggested_product: Agent::Overview.suggested(record)
        }.merge(counts ? { counts: counts } : {})
      end

      # With what may be done to the comment now, and why the rest may not:
      # `actions` are open, `refusals` name the reason of each other action the
      # platform has.
      def comment(record)
        refusals = refusals_of(record)
        {
          id: record.id, external_id: record.external_id, parent_external_id: record.parent_external_id, message_id: record.message_id,
          own: record.own, author_name: record.author_name, text: record.text, attachment_type: record.attachment_type,
          written_at: record.written_at, edited_at: record.edited_at, state: record.state, liked: record.liked, from_ad: record.from_ad,
          reply_external_id: record.reply_external_id, private_message: private_message(record),
          actions: refusals.select { |_action, reason| reason.nil? }.keys,
          refusals: refusals.compact.transform_values { |reason| { code: reason, message: I18n.t("inclamo.comments.errors.#{reason}") } }
        }
      end

      # The one private message, with the direct conversation it was written into.
      def private_message(comment)
        return unless comment.private_message_state

        { state: comment.private_message_state, at: comment.private_message_at, conversation_id: comment.direct_message&.conversation&.display_id }
      end

      def action(record)
        {
          id: record.id, comment_id: record.comment_id, kind: record.kind, outcome: record.outcome, external_id: record.external_id,
          product_id: record.product_id, error_code: record.error_code, error_reason: record.error_reason, created_at: record.created_at
        }
      end

      def refusals_of(comment)
        rules = comment.platform_rules
        Platform::ACTIONS.select { |action| rules.offers?(action) }.index_with { |action| rules.refusal(action, comment) }
      end
      private_class_method :refusals_of, :subscription
    end
  end
end
