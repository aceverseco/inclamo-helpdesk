# frozen_string_literal: true

module Inclamo
  module Meta
    # What Meta sends the helpdesk about one Page. Meta keeps one list of
    # fields for an app and a Page, whatever number of accounts connected the
    # Page, and does not say whether writing it adds to the list or replaces it:
    # it is read, written as a whole and read again. Private messages are always
    # in it, and so is every field Meta reports that is not ours; the comments
    # of the Page are only while somebody set them up.
    #
    # Instagram's comments have no field of a Page: they are switched on once
    # for the app, in Meta's dashboard, and come when the app is subscribed to
    # the linked Page at all.
    class PageSubscription
      # As Chatwoot subscribes a Page (Channel::FacebookPage#subscribe).
      PRIVATE_MESSAGES = %w[messages message_deliveries message_echoes message_reads standby messaging_handovers messaging_postbacks].freeze
      COMMENTS = 'feed'
      TIME_LIMIT = 10 # seconds for all the calls together
      LOCKED_FOR = 60 # seconds
      LOOK_AGAIN_IN = 20.seconds

      # Brings the subscription in order and records the result with every
      # setup of the Page; a refusal of Meta's is recorded, never raised. True
      # when Meta was silent and there is no setup to record that with. While
      # someone else is at it nothing is done here, only later: they may have
      # read the setups before the caller changed them.
      def self.reconcile(page_id, deadline: Deadline.new(TIME_LIMIT))
        key = "inclamo:meta:subscription:#{page_id}"
        owner = SecureRandom.hex(8)
        unless ::Redis::Alfred.set(key, owner, nx: true, ex: LOCKED_FOR)
          SubscriptionJob.set(wait: LOOK_AGAIN_IN).perform_later(page_id)
          return
        end

        begin
          new(page_id, deadline).reconcile
        ensure
          ::Redis::Alfred.delete_if_equals(key, owner)
        end
      end

      # Whether any of these tokens has the Page at Meta.
      def self.held?(page_id, tokens)
        new(page_id, Deadline.new(TIME_LIMIT)).held?(tokens)
      end

      def initialize(page_id, deadline)
        @page_id = page_id
        @deadline = deadline
        @client = Client.new
        # Whether Meta said nothing when it was asked last.
        @silent = false
        @app_id = Meta.app_id
        @setups = MetaCommentSource.of_page(page_id).to_a
        @comments = @setups.any? { |setup| setup.network == 'facebook' && setup.wanted? }
      end

      def reconcile
        problem = bring_in_order
        @setups.group_by { |setup| state(setup, problem) }.each do |(status, reason, checked), setups|
          MetaCommentSource.where(id: setups.map(&:id)).update_all( # rubocop:disable Rails/SkipsModelValidations
            subscription_status: status, subscription_problem: reason, subscription_checked_at: checked ? Time.current : nil,
            updated_at: Time.current
          )
        end
        @setups.empty? && @silent
      end

      # Meta shows a Page's subscriptions only to a token of that Page, and not
      # to every one: it may lack the permission for this and still serve private
      # messages, so then Meta is asked whose token it is. So it is after a
      # silence, which may be about this token alone. While Meta says neither,
      # the token has the Page: the app taken off would end the messages of
      # whoever it belongs to.
      def held?(tokens)
        tokens.any? do |token|
          read(token)
          true
        rescue Error => e
          next false unless e.silent? || e.status == Error::PERMISSION

          grants = GrantsReader.ask([[token, @page_id]], deadline: @deadline).first
          grants.ok? || (e.silent? && !grants.dead?)
        end
      end

      private

      # What stands in the way, nil when nothing does.
      def bring_in_order
        return Error::UNAVAILABLE unless @app_id

        refusal = nil
        # What Meta refuses to one token another account's may do. A silence ends
        # the search, and says more than that an earlier token is no good.
        tokens.each do |token|
          return write_and_check(token)
        rescue Error => e
          Rails.logger.warn("Inclamo: the subscription of Page #{@page_id} is not in order. #{e.message}")
          @silent = e.silent?
          refusal = e if refusal.nil? || @silent
          break if @silent
        end
        refusal&.status
      end

      # The accounts with a setup first, then the one connected last.
      def tokens
        inbox_ids = @setups.select(&:wanted?).map(&:inbox_id)
        channels = Channel::FacebookPage.where(page_id: @page_id).includes(:inbox).order(id: :desc)
        channels.partition { |channel| inbox_ids.include?(channel.inbox&.id) }.flatten.map(&:page_access_token)
      end

      def write_and_check(token)
        now = read(token)
        fields = (PRIVATE_MESSAGES | now) - [COMMENTS] + (@comments ? [COMMENTS] : [])
        return if fields.sort == now.sort

        @client.post(path, params: { subscribed_fields: fields.join(',') }, token: token, time_limit: @deadline.left)
        now = read(token)
        return if (fields - now).empty? && now.include?(COMMENTS) == @comments

        raise Error, Error::UNAVAILABLE
      end

      # The fields Meta has for this app now; none when it is not subscribed.
      # An answer that leaves them out is no answer: what is not known cannot
      # be written back.
      def read(token)
        apps = @client.object(path, token: token, time_limit: @deadline.left)['data']
        app = apps.grep(Hash).find { |one| one['id'].to_s == @app_id } if apps.is_a?(Array)
        fields = app ? app['subscribed_fields'] : []
        raise Error, Error::UNAVAILABLE unless apps.is_a?(Array) && fields.is_a?(Array)

        @fields = fields.uniq
      end

      def path
        "#{URI.encode_www_form_component(@page_id)}/subscribed_apps"
      end

      # [status, problem, whether Meta was heard] of a setup. One that is not
      # wanted any more (its account is no longer offered comments) waits, once
      # the Page is in order.
      def state(setup, problem)
        return [problem ? 'failed' : 'pending', problem, true] unless setup.wanted?
        return ['active', nil, true] if problem.nil? || (setup.network == 'instagram' && @fields.present?)
        # Meta said nothing and nothing was written: the comments that came in
        # go on coming in for all anybody knows. The hourly job looks again.
        return ['active', nil, false] if setup.subscription_status == 'active' && @silent && @fields.nil?

        ['failed', problem, true]
      end
    end
  end
end
