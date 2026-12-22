# frozen_string_literal: true

module Inclamo
  module Comments
    # The subscription of a Page to its feed, by which Facebook sends what is
    # commented there (capability social-comments). Chatwoot subscribes a Page
    # once, to direct messages, and hides an error; this is a checked call of our
    # own, after a connection, a new sign-in and a change of either switch.
    # The Page's fields of direct messages are never taken away
    # (FacebookClient#subscribe_to_feed).
    #
    # What came of it stays on the account of comments:
    # - `subscribed`, or empty once the feed is taken back or was never asked for;
    # - `refused`, with a short code in subscription_error: asked again after a
    #   new sign-in or a change of the switch, or when an administrator asks;
    # - no answer: the code, without a time in subscription_checked_at, and the
    #   next run asks again;
    # - the Page's sign-in was refused (sign_in_refused?), or the feed could not
    #   be taken back: asked again every RETRY_AFTER and after a new sign-in.
    class FeedSubscription
      RETRY_AFTER = 1.hour
      # Seconds for each of the up to three calls: an administrator may be waiting.
      TIME_LIMIT = 4

      # Whether Facebook refused the token of the Page of this inbox when it was
      # last asked about the subscription.
      def self.sign_in_refused?(direct_inbox_id)
        Inclamo::CommentAccount.on_platform(FACEBOOK).exists?(direct_inbox_id: direct_inbox_id, subscription_error: Connections::PAGE_SIGN_IN)
      end

      # `record` is a Page's account of comments.
      def initialize(record)
        @record = record
        @page = record.page
      end

      # Brings the subscription in step with the switches, when there is
      # something to ask. Without a token that works nothing can be asked.
      def sync(ask_again: false)
        return if @page.nil? || @page.reauthorization_required?
        return forget if !wanted? && @record.subscription == Inclamo::CommentAccount::SUBSCRIPTION_REFUSED

        ask if due? || (ask_again && wanted?)
      end

      private

      def wanted?
        @record.enabled? && Comments.offered_to?(@record.account_id, FACEBOOK)
      end

      # Whether the last answer is still the one that is wanted.
      def settled?
        return @record.subscription.nil? && @record.subscription_error.nil? unless wanted?

        @record.subscription.present? && @record.subscription_error != Connections::PAGE_SIGN_IN
      end

      def due?
        return false if settled? && !wanted?

        checked_at = @record.subscription_checked_at
        return true if checked_at.nil? || @page.updated_at > checked_at

        !settled? && (@record.subscription_error.nil? || checked_at < RETRY_AFTER.ago)
      end

      def ask
        asked_at = Time.current
        client = FacebookClient.for_page(@page, time_limit: TIME_LIMIT)
        fields = wanted? ? client.subscribe_to_feed : client.unsubscribe_from_feed
        # Meta may answer "success" and leave the fields as they were.
        raise Error::Refused, 'the subscription did not change' if fields.include?(FacebookClient::FEED_FIELD) != wanted?

        wanted? ? store(Inclamo::CommentAccount::SUBSCRIBED, nil, asked_at) : forget
      rescue Error => e
        failed(e, asked_at)
      end

      def failed(error, asked_at)
        Rails.logger.warn("[inclamo comments] the feed subscription of comment account #{@record.id} was not changed: #{error.class.name} " \
                          "code=#{error.code.inspect} trace_id=#{error.trace_id.inspect}")
        code = NotAllowed.of(error).code
        case error
        when Error::Refused then refused(code, asked_at)
        when Error::Unauthorized, Error::NotConfigured then store(@record.subscription, code, asked_at)
        else store(@record.subscription, code, nil)
        end
      end

      def refused(code, asked_at)
        return store(@record.subscription, code, asked_at) unless wanted?

        # Refused before and since: the section says since when.
        since = @record.subscription_checked_at if @record.subscription == Inclamo::CommentAccount::SUBSCRIPTION_REFUSED
        since = asked_at if since.nil? || @page.updated_at > since
        store(Inclamo::CommentAccount::SUBSCRIPTION_REFUSED, code, since)
      end

      def forget
        store(nil, nil, nil)
      end

      # A switch turned while Meta was asked leaves the answer unchecked, so that
      # the next run asks again.
      def store(subscription, error, checked_at)
        asked_for = wanted?
        @record.with_lock do
          @record.update!(subscription: subscription, subscription_error: error, subscription_checked_at: (checked_at if wanted? == asked_for))
        end
      end
    end
  end
end
