# frozen_string_literal: true

module Inclamo
  module Comments
    # Keeps the accounts of comments (Inclamo::CommentAccount) in step with the
    # Pages connected in Chatwoot, the installation's switches and the stores'
    # own (capability social-comments): the comments inbox and its members, the
    # Page's subscription to its feed (FeedSubscription), and the reason an
    # account stopped with the time it did.
    #
    # - A connected Page gets an account, and the Instagram account linked to it
    #   gets another, each on the platforms that are on for the store.
    # - Its comments are received once the platform confirmed that the connected
    #   token is the Page's own: Chatwoot connects any id with any token. They
    #   belong to one store of the installation: with the Page connected in a
    #   second one they stay with the first, and the second is told so.
    # - An Instagram account connected with Instagram's own sign-in gets a row
    #   that only says so: its comments need the Page it is linked to.
    # - A TikTok account's row is made when its owner authorizes the app
    #   (Tiktok::Connect). It has no other inbox, and stops when that authorization
    #   ends, for the reason the authorization says (Inclamo::CommentAuthorization).
    # - An account that stopped starts again by itself once its reason is gone.
    #   Comments written meanwhile open conversations only after a new sign-in;
    #   any other break is a new start.
    #
    # A new comments inbox is the team's, until the store's switch gives it to
    # the AI agent (Inclamo::Comments::Agent::Switch).
    module Connections
      # Why an account's comments are not received although its switch is on.
      NOT_OFFERED = 'not_offered' # the installation's switch or its list
      INBOX_DELETED = 'inbox_deleted' # the Page's inbox is gone
      PAGE_SIGN_IN = 'page_sign_in' # the Page needs a new sign-in
      INSTAGRAM_UNLINKED = 'instagram_unlinked' # the Page has another Instagram account now
      INSTAGRAM_SIGN_IN = 'instagram_sign_in' # connected with Instagram's own sign-in, without a Page
      HELD_ELSEWHERE = 'held_elsewhere' # another store of the installation has its comments
      NOT_CONFIRMED = 'not_confirmed' # the platform has not confirmed the Page's token yet
      # Comments written while only a sign-in was missing open conversations afterwards.
      SIGN_IN_HELPS = [PAGE_SIGN_IN, *Inclamo::CommentAuthorization::SIGN_IN_HELPS].freeze

      CHANNELS = %w[Channel::FacebookPage Channel::Instagram].freeze
      NEVER_READ = { read_failures: 0, read_failing_since: nil, read_error: nil }.freeze
      NOT_SUBSCRIBED = { subscription: nil, subscription_error: nil, subscription_checked_at: nil }.freeze

      module_function

      # Every connected Page and every account of comments; run every five
      # minutes (SyncConnectionsJob). A new sign-in changes the Page's channel, so
      # it is noticed here too. One that fails does not hold the others. A private
      # message whose process stopped in the middle is settled as unknown here.
      def sync_all
        connected_inboxes.find_each { |inbox| apart(inbox.account) { sync_inbox(inbox) } }
        Inclamo::CommentAccount.where(direct_inbox_id: nil).find_each { |record| apart(record.account) { settle(record) } }
        Inclamo::CommentAction.private_messages.left_behind.find_each { |action| apart(action.account) { action.failed!(Error::Timeout.new) } }
      end

      # One Page's inbox: just connected, or asked about by an administrator, who
      # has the platform asked again whatever it answered before (`ask_again`).
      def sync_inbox(inbox, ask_again: false)
        claim_accounts(inbox)
        records = Inclamo::CommentAccount.where(direct_inbox_id: inbox.id).order(:id).to_a
        confirm(inbox, records, ask_again: ask_again) if inbox.facebook?
        records.each { |record| FeedSubscription.new(record).sync(ask_again: ask_again) if record.platform == FACEBOOK && record.confirmed_at? }
        records.each { |record| settle(record) }
      end

      # The store's own switch of one account. Turned on, it is a new start.
      def switch(record, enabled)
        return record if record.enabled? == enabled

        record.update!(enabled: enabled, started_at: nil, subscription_checked_at: nil, **NEVER_READ)
        sync_record(record)
      end

      # Asks the platform about one account again, and has it read.
      def recheck(record)
        Tiktok::WebhookRegistration.ask_again if record.platform == TIKTOK && record.subscription_error
        sync_record(record, ask_again: true)
        PollAccountJob.perform_later(record.id) if record.receiving?
        record
      end

      # An inbox is about to be deleted: a comments inbox, or the Page's inbox of
      # one or two accounts of comments. Called for every inbox, before the row
      # goes. An account left with neither inbox goes too, so the Page may be
      # connected by another store. One whose comments inbox is deleted is turned
      # off, or the next sync would make the inbox again.
      def inbox_deleted(inbox)
        Inclamo::CommentAccount.where(direct_inbox_id: inbox.id).find_each do |record|
          # Chatwoot takes the whole subscription of the Page away with its channel.
          have_holder_subscribe(record)
          next record.destroy! unless record.inbox_id

          # Chatwoot unsubscribes the Page as its channel goes.
          stop!(record, INBOX_DELETED, direct_inbox: nil, **NOT_SUBSCRIBED)
        end
        Inclamo::CommentAccount.where(inbox_id: inbox.id).find_each do |record|
          next record.destroy! unless record.direct_inbox_id

          record.update!(inbox: nil, enabled: false, started_at: nil, subscription_checked_at: nil, **NEVER_READ)
        end
      end

      # Who joins or leaves a Page's inbox joins or leaves its comments inboxes:
      # Chatwoot asks for the members only after it made the inbox. A difference
      # an administrator made in a comments inbox by hand stays.
      def member_added(member)
        comments_inboxes(member.inbox_id).each { |inbox| add_members(inbox, [member.user_id]) }
      end

      def member_removed(member)
        comments_inboxes(member.inbox_id).each { |inbox| inbox.remove_members([member.user_id]) }
      end

      # --- accounts -----------------------------------------------------------

      # The Pages and Instagram accounts of the stores comments are offered to,
      # and every one that has an account of comments already.
      def connected_inboxes
        inboxes = Inbox.where(channel_type: CHANNELS)
        listed = Comments.platforms.any? ? Comments.trial_accounts : []
        return inboxes if listed == :all

        inboxes.where(account_id: listed).or(inboxes.where(id: Inclamo::CommentAccount.select(:direct_inbox_id)))
      end

      def claim_accounts(inbox)
        channel = inbox.channel
        if inbox.facebook?
          claim(inbox, FACEBOOK, channel.page_id) { page_name(inbox) }
          claim(inbox, INSTAGRAM, channel.instagram_id) { instagram_name(inbox) }
        elsif inbox.instagram_direct?
          claim(inbox, INSTAGRAM, channel.instagram_id) { page_name(inbox) }
        end
      end

      # The row of a Page or an Instagram account, made with the name the block
      # answers, or taken over by the inbox it is connected through now.
      def claim(inbox, platform, external_id, &)
        return if external_id.blank? || !Comments.offered_to?(inbox.account_id, platform)

        record = known(inbox, platform, external_id) || create_record(inbox, platform, external_id, &)
        return unless free?(record, inbox)

        record.update!(direct_inbox: inbox)
        add_members(record.inbox, inbox.inbox_members.pluck(:user_id)) if record.inbox
      end

      def known(inbox, platform, external_id)
        Inclamo::CommentAccount.find_by(account_id: inbox.account_id, platform: platform, external_id: external_id)
      end

      # Whether the account has no Page of its own, or not any more, so that this
      # inbox may carry it on.
      def free?(record, inbox)
        return true if record.direct_inbox.nil?
        return false if !inbox.facebook? || record.direct_inbox_id == inbox.id

        record.direct_inbox.instagram_direct? || record.stopped_reason == INSTAGRAM_UNLINKED
      end

      def create_record(inbox, platform, external_id)
        name = yield
        Inclamo::CommentAccount.transaction(requires_new: true) do
          Inclamo::CommentAccount.create!(account_id: inbox.account_id, direct_inbox: inbox, platform: platform, external_id: external_id, name: name)
        end
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
        # Another run made it at the same moment.
        known(inbox, platform, external_id) || raise
      end

      # Asks whose token the Page's channel holds, for its accounts that are not
      # confirmed yet. The Instagram account's id is what Facebook answered to
      # the same token, so the Page's own answer stands for both.
      def confirm(inbox, records, ask_again:)
        page = inbox.channel
        waiting = records.select { |record| !record.confirmed_at? && Comments.offered_to?(record.account_id, record.platform) }
        held, waiting = waiting.partition(&:holder_elsewhere)
        held.each { |record| have_holder_subscribe(record, since: page.updated_at) }
        return if waiting.empty? || page.reauthorization_required?
        return unless ask_again || waiting.any? { |record| confirmation_due?(record, page) }

        own = FacebookClient.for_page(page, time_limit: FeedSubscription::TIME_LIMIT).token_owner == page.page_id
        waiting.each { |record| own ? record.confirm! : not_confirmed!(record, PAGE_SIGN_IN) }
      rescue Error => e
        Rails.logger.warn("[inclamo comments] the Page of inbox #{inbox.id} was not confirmed: #{e.class.name} code=#{e.code.inspect}")
        waiting.each { |record| not_confirmed!(record, (PAGE_SIGN_IN if e.is_a?(Error::Unauthorized))) }
      end

      # A refused token is asked about again after a new sign-in and every
      # FeedSubscription::RETRY_AFTER, a call without an answer with the next run.
      def confirmation_due?(record, page)
        checked_at = record.subscription_checked_at
        checked_at.nil? || page.updated_at > checked_at || checked_at < FeedSubscription::RETRY_AFTER.ago
      end

      def not_confirmed!(record, error)
        record.update!(subscription_error: error, subscription_checked_at: (Time.current if error))
      end

      # Whenever a store connects a Page, Chatwoot subscribes it to direct messages
      # alone, and unsubscribes it when it goes. The store that has the Page's
      # comments then asks for the feed again.
      def have_holder_subscribe(record, since: Time.current)
        return if record.confirmed_at? || record.platform != FACEBOOK

        holder = record.holder_elsewhere
        checked_at = holder&.subscription_checked_at
        holder.update!(subscription_checked_at: nil) if checked_at && checked_at < since
      end

      # The account's own name on the platform, as Chatwoot read it, else the inbox's.
      def page_name(inbox)
        inbox.channel.provider_name.presence || inbox.name
      end

      # Chatwoot keeps only the id of a Page's Instagram account.
      def instagram_name(inbox)
        page = inbox.channel
        client = InstagramClient.new(account_id: page.instagram_id, page_id: page.page_id, access_token: page.page_access_token,
                                     time_limit: FeedSubscription::TIME_LIMIT)
        client.username || "#{page_name(inbox)} (Instagram)"
      rescue Error
        "#{page_name(inbox)} (Instagram)"
      end

      # --- state --------------------------------------------------------------

      # One account, after something about it changed.
      def sync_record(record, **)
        record.direct_inbox ? sync_inbox(record.direct_inbox, **) : settle(record)
        record.reload
      end

      def settle(record)
        reason = stop_reason(record)
        return start!(record) unless reason

        record.platform == TIKTOK ? stop!(record, reason, **NOT_SUBSCRIBED) : stop!(record, reason)
      end

      def stop_reason(record)
        return NOT_OFFERED unless Comments.offered_to?(record.account_id, record.platform)
        return tiktok_stop_reason(record) if record.platform == TIKTOK
        return INSTAGRAM_SIGN_IN if record.direct_inbox&.instagram_direct?

        page = record.page
        return INBOX_DELETED unless page
        return INSTAGRAM_UNLINKED if record.platform == INSTAGRAM && page.instagram_id != record.external_id

        return HELD_ELSEWHERE if !record.confirmed_at? && record.holder_elsewhere
        return PAGE_SIGN_IN if page.reauthorization_required? || FeedSubscription.sign_in_refused?(record.direct_inbox_id)
        return if record.confirmed_at?

        record.subscription_error == PAGE_SIGN_IN ? PAGE_SIGN_IN : NOT_CONFIRMED
      end

      def tiktok_stop_reason(record)
        authorization = record.authorization
        return if authorization&.live?

        authorization&.ended_reason || Inclamo::CommentAuthorization::DISCONNECTED
      end

      # Keeps the time of the first of several reasons in a row: since when
      # nothing is received.
      def stop!(record, reason, **more)
        more[:started_at] = nil unless SIGN_IN_HELPS.include?(reason)
        record.update!(stopped_reason: reason, stopped_at: record.stopped_at || Time.current, **more)
      end

      def start!(record)
        record.with_lock do
          record.assign_attributes(stopped_reason: nil, stopped_at: nil)
          record.started_at ||= Time.current if record.enabled?
          record.save!
          Mapping.create_inbox!(record) if record.enabled? && record.inbox_id.nil?
        end
      end

      # --- members --------------------------------------------------------------

      def comments_inboxes(direct_inbox_id)
        Inbox.where(id: Inclamo::CommentAccount.where(direct_inbox_id: direct_inbox_id).select(:inbox_id))
      end

      def add_members(inbox, user_ids)
        missing = user_ids - inbox.inbox_members.pluck(:user_id)
        inbox.add_members(missing) if missing.any?
      end

      def apart(account)
        yield
      rescue StandardError => e
        Rails.logger.error("[inclamo comments] the comments of account #{account&.id} were not brought in step: #{e.class.name}")
        ChatwootExceptionTracker.new(e, account: account).capture_exception
      end
      private_class_method :connected_inboxes, :claim_accounts, :claim, :known, :confirm, :confirmation_due?, :not_confirmed!, :have_holder_subscribe,
                           :free?, :create_record, :page_name, :instagram_name, :settle, :stop_reason, :tiktok_stop_reason,
                           :stop!, :start!, :comments_inboxes, :add_members, :apart
    end
  end
end
