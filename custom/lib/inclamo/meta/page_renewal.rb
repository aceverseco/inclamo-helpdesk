# frozen_string_literal: true

module Inclamo
  module Meta
    # Takes the token of a Facebook login for a Page that is connected already.
    # A login gives what the person granted this time, which may be less than
    # the Page has: the stored access works for the private messages, so it is
    # replaced only by one that can do everything it can. Nothing is written
    # before all of that is known.
    class PageRenewal
      # The login does not do; `lost` names what it could not do any more.
      class Refused < StandardError
        attr_reader :code, :lost

        def initialize(code, lost: nil)
          super(code.to_s)
          @code = code
          @lost = lost
        end
      end

      FIELDS = 'id,access_token,instagram_business_account'
      # A token is about 200 characters.
      LOGIN = /\A[^[:space:]]{1,2000}\z/

      def initialize(channel, login, deadline:)
        @channel = channel
        @login = login
        @deadline = deadline
        @client = Client.new
      end

      # Yields before anything is written: the caller's last word. Raises
      # Refused, or Error when Meta did not answer.
      def call(&)
        user_token = exchange
        page = find_page(user_token)
        grants = replace(page, user_token, &)
        GrantsReader.remember(@channel, grants)
        settle
      end

      private

      # A login's token lives for an hour or two; the one it is exchanged for,
      # for about 60 days, and the Page's token got with that one does not end.
      def exchange
        raise Refused, :login_refused unless @login.is_a?(String) && @login.match?(LOGIN)

        params = { grant_type: 'fb_exchange_token', client_id: Meta.app_id, client_secret: Meta.app_secret, fb_exchange_token: @login }
        ask_for_login { |time| @client.object('oauth/access_token', params: params, time_limit: time) }['access_token'].presence ||
          raise(Error, Error::UNAVAILABLE)
      end

      # The Page as this login has it, wherever in the person's list.
      def find_page(user_token)
        after = nil
        loop do
          list = ask_for_login { |time| @client.page('me/accounts', fields: FIELDS, token: user_token, after: after, time_limit: time) }
          page = list.items.find { |one| one['id'].to_s == @channel.page_id }
          return page if page && page['access_token'].present?
          raise Refused, :page_not_offered if page || list.after.nil? || list.after == after

          after = list.after
        end
      end

      # Meta's own "no" is about the login; anything that may pass is not.
      def ask_for_login
        yield @deadline.left
      rescue Error => e
        raise if e.transient?

        raise Refused, :login_refused
      end

      # When someone else renewed the access meanwhile, the login is compared
      # with theirs; the deadline ends that.
      def replace(page, user_token)
        instagram_id = page.dig('instagram_business_account', 'id')&.to_s || @channel.instagram_id
        loop do
          stored = @channel.page_access_token
          grants = compare(page['access_token'], stored, instagram_id)
          yield
          return grants if store(stored, user_access_token: user_token, page_access_token: page['access_token'], instagram_id: instagram_id)
        end
      end

      # The Grants of the login's Page token.
      def compare(given, stored, instagram_id)
        given, stored = GrantsReader.ask([given, stored].map { |token| [token, @channel.page_id] }, deadline: @deadline)
        # Meta still lists a Page the person left out, with a token that is not valid.
        raise Refused, :page_not_offered if given.dead?
        raise Error, Error::UNAVAILABLE unless given.known? && stored.known?

        lost = lost(given, stored, instagram_id)
        raise Refused.new(:fewer_permissions, lost: lost) if lost.any?

        given
      end

      # Without an Instagram account its permissions do nothing for the Page.
      def lost(given, stored, instagram_id)
        ids = [@channel.page_id, instagram_id].compact
        permissions = Comments::PERMISSIONS.reject { |name| instagram_id.nil? && name.start_with?(Grants::OF_INSTAGRAM) }
        permissions.select { |name| !given.holds?(name, ids) && (name == Comments::MESSAGING || stored.holds?(name, ids)) }
      end

      # False when the stored token is not the one that was compared.
      def store(compared, **facts)
        @channel.with_lock do
          next false unless @channel.page_access_token == compared

          @channel.update!(**facts)
        end
      end

      # The subscription first: `reauthorized!` has a job look at it too, and
      # the person is told what comes out here.
      def settle
        PageSubscription.reconcile(@channel.page_id, deadline: @deadline) if MetaCommentSource.of_page(@channel.page_id).exists?
      ensure
        @channel.reauthorized!
      end
    end
  end
end
