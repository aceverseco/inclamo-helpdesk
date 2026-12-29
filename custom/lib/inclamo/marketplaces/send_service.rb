# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # A reply in the inbox of a shop on a marketplace (capability
    # marketplace-replies), sent by SendReplyJob through
    # ExternalChannels::SendReplyRouting. It decides whether the reply may leave
    # and when; Sending::Courier takes it there. One that does not leave is
    # marked as failed with the reason: a person must not take it for sent.
    class SendService < ::Base::SendOnChannelService
      # How often a reply comes again, a second or more apart, for its files and
      # for whoever has the dialog's turn, and when a call of the platform is used
      # up for a moment (MethodBudget). For a reply before it, it comes as long as
      # that one does.
      TIMES = { files: 10, turn: 100, calls: 10 }.freeze
      # Where many replies wait for one call, each of them comes soon and finds it
      # used up again.
      BETWEEN_CALLS = 20 # seconds
      COMES_AGAIN = 'inclamo:marketplace:again:%<reason>s:%<id>d'

      private

      def channel_class
        ::Channel::Api
      end

      # A blocked reply has the platform's id, and Retry still gets its answer.
      def outgoing_message_originated_from_channel?
        super && keys.none?(&:blocked?)
      end

      def perform_reply
        Sending::Promise.came!(message.id)
        waits_for = attempt unless over? || filed_from_there?
        waits_for ? come_again(waits_for) : Sending::Promise.kept!(message.id)
      rescue NotSent => e
        outcome.failed!(e)
        Sending::Promise.kept!(message.id)
      rescue ActiveRecord::RecordNotFound
        # Deleted with its conversation or its inbox while it was on its way.
        nil
      end

      # Given up since this job was queued.
      def over?
        message.failed? || message.deleted
      end

      def filed_from_there?
        dialog = Inclamo::MarketplaceThread.where(conversation_id: message.conversation_id)
        Inclamo::MarketplaceMessageKey.received.where(thread: dialog).exists?(chatwoot_message_id: message.id)
      end

      # Sends the reply if it may leave now, and answers what it waits for if not.
      def attempt
        thread = dialog
        return :files if files_to_come? && !too_often?(:files)

        waits_for = :turn
        free = Sending::Turn.take(thread.id) { |turn| waits_for = carry(turn, thread) }
        Settle.later(thread) if free
        waits_for
      end

      # Where the reply goes. Whatever is wrong is found before the turn is taken.
      def dialog
        blocked = keys.find(&:blocked?)
        raise outcome.blocked(blocked) if blocked

        refuse(:not_built) if adapter.nil? || adapter.replies_not_built?
        connection = Inclamo::MarketplaceConnection.readable.find_by(inbox_id: inbox.id) || refuse(:not_connected)
        @thread = connection.threads.find_by(conversation_id: message.conversation_id) || refuse(:no_dialog)
        refuse(:closed) if @thread.closed && !adapter.reopens?
        @thread
      end

      def carry(turn, thread)
        message.reload
        return if over? || message.source_id.present?
        return :earlier if Sending::Promise.before?(thread, message, first: ::Redis::Alfred.get(again(:earlier)).nil?)

        Sending::Courier.new(message, thread.reload, adapter, turn).call
        nil
      rescue Error::MethodOverBudget => e
        @used_up = e
        :calls
      end

      # Chatwoot stores the files of a reply after it has queued this job, which
      # it lets wait two seconds: too little for a large file or a slow storage.
      # What the storage cannot tell is found out when the files are read.
      def files_to_come?
        blobs = message.attachments.filter_map { |attachment| attachment.file.blob if attachment.file.attached? }
        blobs.any? { |blob| !blob.service.exist?(blob.key) }
      rescue StandardError
        false
      end

      # After the turn is given back, or it would find it taken.
      def come_again(reason)
        times = again(reason)
        if too_often?(reason)
          ::Redis::Alfred.delete(times)
          raise NotSent.for(@used_up, adapter) if reason == :calls

          return outcome.given_up!
        end

        ::Redis::Alfred.incr(times)
        ::Redis::Alfred.expire(times, 1.hour.to_i)
        Sending::Promise.renew!(@thread, message.id)
        SendReplyJob.set(wait: reason == :calls ? until_calls : 1.second).perform_later(message.id)
      end

      # No longer than Promise.before? takes a reply for one that is coming.
      def until_calls
        Pace.own(@used_up.retry_after.clamp(BETWEEN_CALLS, MethodBudget::WINDOW)).seconds
      end

      def too_often?(reason)
        TIMES.key?(reason) && ::Redis::Alfred.get(again(reason)).to_i >= TIMES[reason]
      end

      def again(reason)
        format(COMES_AGAIN, reason: reason, id: message.id)
      end

      def refuse(code)
        raise NotSent.new(code, platform: adapter&.title || ExternalChannels.for(inbox)&.platform)
      end

      def adapter
        @adapter ||= Marketplaces.adapter_class(ExternalChannels.for(inbox)&.platform)
      end

      def keys
        Inclamo::MarketplaceMessageKey.parts_of(message.id).to_a
      end

      def outcome
        Sending::Outcome.new(@thread, message.id, adapter)
      end
    end
  end
end
