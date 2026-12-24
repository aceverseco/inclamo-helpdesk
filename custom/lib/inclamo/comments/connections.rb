# frozen_string_literal: true

module Inclamo
  module Comments
    # Keeps the accounts of comments (Inclamo::CommentAccount) in step with what
    # was set up (Inclamo::MetaCommentSource, capability meta-comment-access), the
    # connected Pages and the installation's switches and the stores' own
    # (capability social-comments): the comments inbox and its members, and the
    # reason an account stopped with the time it did.
    #
    # - A Page or an Instagram account gets a row once an administrator set its
    #   comments up, and receives those written after that moment. What Meta
    #   allows, whose the Page's token is and the Page's subscription were seen to
    #   there (Inclamo::Meta), and are not asked about again.
    # - The comments of a Page go to one store of the installation: when a second
    #   one sets the same Page up they stay with the first, and the second is told
    #   so. It receives them once the first has let the Page's inbox go.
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
      NOT_OFFERED = 'not_offered' # the installation's switch or its list, or the account is suspended
      INBOX_DELETED = 'inbox_deleted' # the Page's inbox is gone
      NOT_SET_UP = 'not_set_up' # nobody set its comments up
      PAGE_SIGN_IN = 'page_sign_in' # the Page needs a new sign-in
      INSTAGRAM_UNLINKED = 'instagram_unlinked' # the Page has another Instagram account now
      HELD_ELSEWHERE = 'held_elsewhere' # another store of the installation has its comments
      # Comments written while only a sign-in was missing open conversations afterwards.
      SIGN_IN_HELPS = [PAGE_SIGN_IN, *Inclamo::CommentAuthorization::SIGN_IN_HELPS].freeze

      NEVER_READ = { read_failures: 0, read_failing_since: nil, read_error: nil }.freeze
      NOT_SUBSCRIBED = { subscription: nil, subscription_error: nil, subscription_checked_at: nil }.freeze
      # Seconds for the name of an Instagram account.
      TIME_LIMIT = 4

      module_function

      # Everything set up and every account of comments; run every five minutes
      # (SyncConnectionsJob). A new sign-in changes the Page's channel, so it is
      # noticed here too. One that fails does not hold the others. A private
      # message whose process stopped in the middle is settled as unknown here.
      def sync_all
        inboxes_with_comments.find_each { |inbox| apart(inbox.account) { sync_inbox(inbox) } }
        Inclamo::CommentAccount.where(direct_inbox_id: nil).find_each { |record| apart(record.account) { settle(record) } }
        Inclamo::CommentAction.private_messages.left_behind.find_each { |action| apart(action.account) { action.failed!(Error::Timeout.new) } }
      end

      # One Page's inbox: something was just set up in it, or an administrator asks.
      def sync_inbox(inbox)
        setups = Inclamo::MetaCommentSource.where(inbox_id: inbox.id).order(:id)
        # A claimed account may be another inbox's now: its Instagram moved to another Page.
        claimed = setups.filter_map { |setup| claim(setup) if Comments.offered_to?(setup.account_id, setup.network) }
        (claimed | Inclamo::CommentAccount.where(direct_inbox_id: inbox.id).order(:id)).each { |record| settle(record) }
      end

      # The store's own switch of one account. Turned on, it is a new start.
      def switch(record, enabled)
        return record if record.enabled? == enabled

        record.update!(enabled: enabled, started_at: nil, **NEVER_READ)
        sync_record(record)
      end

      # Asks the platform about one account again, and has it read. A Page's
      # subscription is Inclamo::Meta's to bring in order.
      def recheck(record)
        setup = record.setup
        Inclamo::Meta::SubscriptionJob.perform_later(record.page.page_id) if setup && record.page && setup.subscription_status != 'active'
        Tiktok::WebhookRegistration.ask_again if record.platform == TIKTOK && record.subscription_error
        sync_record(record)
        PollAccountJob.perform_later(record.id) if record.receiving?
        record
      end

      # An inbox is about to be deleted: a comments inbox, or the Page's inbox of
      # one or two accounts of comments, whose setup goes with it. Called for
      # every inbox, before the row goes. An account left with neither inbox goes
      # too. One whose comments inbox is deleted is turned off, or the next sync
      # would make the inbox again.
      def inbox_deleted(inbox)
        Inclamo::CommentAccount.where(direct_inbox_id: inbox.id).find_each do |record|
          next record.destroy! unless record.inbox_id

          # Another store that set the Page up may have its comments now.
          stop!(record, INBOX_DELETED, direct_inbox: nil, confirmed_at: nil)
        end
        Inclamo::CommentAccount.where(inbox_id: inbox.id).find_each do |record|
          next record.destroy! unless record.direct_inbox_id

          record.update!(inbox: nil, enabled: false, started_at: nil, **NEVER_READ)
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

      # The Pages' inboxes with something set up, and those of every account of
      # comments there is.
      def inboxes_with_comments
        setups = Inclamo::MetaCommentSource.select(:inbox_id)
        Inbox.where(id: setups).or(Inbox.where(id: Inclamo::CommentAccount.select(:direct_inbox_id)))
      end

      # The row of a Page or an Instagram account that was set up, made now or
      # carried on by the inbox it was set up in anew. It receives what was
      # written after the setup, and only one store of the installation does.
      def claim(setup)
        record = known(setup) || create_record(setup)
        inbox = inbox_of(setup)
        if record.direct_inbox_id != inbox.id
          # A setup older than the stop is one of another Page's inbox.
          record.update!(direct_inbox: inbox, started_at: (setup.activated_at if record.stopped_at.nil? || setup.activated_at > record.stopped_at))
          add_members(record.inbox, inbox.inbox_members.pluck(:user_id)) if record.inbox
        end
        record.confirm! unless record.confirmed_at? || record.holder_elsewhere
        record
      end

      # The inbox the source is connected through: that of the setup, unless the
      # Instagram account was linked to another Page of the store since.
      def inbox_of(setup)
        return setup.inbox if setup.network == FACEBOOK || setup.inbox.channel.instagram_id == setup.source_id

        pages = Channel::FacebookPage.where(account_id: setup.account_id, instagram_id: setup.source_id)
        Inbox.where(channel_type: 'Channel::FacebookPage', channel_id: pages.select(:id)).order(:id).last || setup.inbox
      end

      def known(setup)
        Inclamo::CommentAccount.find_by(account_id: setup.account_id, platform: setup.network, external_id: setup.source_id)
      end

      def create_record(setup)
        name = setup.network == INSTAGRAM ? instagram_name(setup) : page_name(setup.inbox)
        Inclamo::CommentAccount.transaction(requires_new: true) do
          Inclamo::CommentAccount.create!(account_id: setup.account_id, direct_inbox: setup.inbox, platform: setup.network, external_id: setup.source_id,
                                          name: name, started_at: setup.activated_at)
        end
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
        # Another run made it at the same moment.
        known(setup) || raise
      end

      # The account's own name on the platform, as Chatwoot read it, else the inbox's.
      def page_name(inbox)
        inbox.channel.provider_name.presence || inbox.name
      end

      # Chatwoot keeps only the id of a Page's Instagram account.
      def instagram_name(setup)
        page = setup.inbox.channel
        client = InstagramClient.new(account_id: setup.source_id, page_id: page.page_id, access_token: page.page_access_token, time_limit: TIME_LIMIT)
        client.username || "#{page_name(setup.inbox)} (Instagram)"
      rescue Error
        "#{page_name(setup.inbox)} (Instagram)"
      end

      # --- state --------------------------------------------------------------

      # One account, after something about it changed.
      def sync_record(record)
        record.direct_inbox ? sync_inbox(record.direct_inbox) : settle(record)
        record.reload
      end

      def settle(record)
        reason = stop_reason(record)
        return start!(record) unless reason

        record.platform == TIKTOK ? stop!(record, reason, **NOT_SUBSCRIBED) : stop!(record, reason)
      end

      def stop_reason(record)
        return NOT_OFFERED unless record.offered?
        return tiktok_stop_reason(record) if record.platform == TIKTOK

        page = record.page
        return INBOX_DELETED unless page
        return INSTAGRAM_UNLINKED if record.platform == INSTAGRAM && page.instagram_id != record.external_id

        setup = record.setup
        return NOT_SET_UP unless setup
        return HELD_ELSEWHERE unless record.confirmed_at?

        PAGE_SIGN_IN if page.reauthorization_required? || setup.subscription_problem == Inclamo::Meta::Error::RECONNECT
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
      private_class_method :inboxes_with_comments, :claim, :inbox_of, :known, :create_record, :page_name, :instagram_name, :settle,
                           :stop_reason, :tiktok_stop_reason, :stop!, :start!, :comments_inboxes, :add_members, :apart
    end
  end
end
