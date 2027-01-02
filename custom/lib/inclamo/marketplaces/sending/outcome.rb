# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Sending
      # What a reply shows the team, after something became known of its parts.
      #
      # It stays "sent" while its parts leave and while somebody still looks for
      # one, as every message does in Chatwoot while a channel is at work. With
      # its last part there it gets the platform's id (`source_id`), and Chatwoot
      # never sends it again; a part that is found after the reply was given up
      # makes it "sent" once more and clears the reason. Whatever keeps a part
      # back makes it "failed", with the reason and with how much of it arrived.
      # Every change is told as one of the message's own, so the page, the AI
      # service and whoever hands a conversation to the team hear of it.
      class Outcome
        # After these it is of no use to say that sending again sends the rest.
        FINAL = %i[blocked cut_otherwise answered_already].freeze
        # These hold also where the fate of a part is open. After any other reason
        # the reply would seem not to be there, and it may be: then it says that
        # nobody could check, and names the reason beside it.
        TRUE_ANYWAY = %i[blocked cut_otherwise not_arrived answered_already].freeze
        # These name nothing somebody could put right.
        NO_CAUSE = %i[unknown unexpected].freeze

        # A reading, an answer and a decision about one dialog do not cross. Only
        # the dialog is locked, and the message after it: whoever files into its
        # conversation, or deletes it, locks the conversation first.
        def self.locking(thread)
          Inclamo::MarketplaceMessageKey.transaction(requires_new: true) do
            Inclamo::MarketplaceThread.lock.find_by(id: thread.id) if thread
            yield
          end
        end

        # `thread` is nil for a reply that has no dialog to go to.
        def initialize(thread, message_id, adapter_class)
          @thread = thread
          @message_id = message_id
          @adapter = adapter_class
        end

        # More is known of the parts now, by the platform's answer or a reading.
        def known!
          self.class.locking(@thread) do
            all = keys
            blocked = all.find(&:blocked?)
            if blocked then blocked!(blocked)
            elsif whole?(all) then show(**arrived_as(all))
            # Nobody is at the rest of it, and more arrived than it says.
            elsif all.none?(&:pending?) && message&.failed? then failed!
            end
          end
        end

        # The reply does not go on: what of it has not left is forgotten, and
        # nobody looks for the rest. Without a `reason`, it is that this is so.
        def failed!(reason = nil)
          self.class.locking(@thread) do
            all = keys
            reason = reason&.on(title)
            reason = in_doubt(reason) if all.any?(&:uncertain?) && TRUE_ANYWAY.exclude?(reason&.code)
            pending = Inclamo::MarketplaceMessageKey.pending.of_reply(@message_id)
            pending.where(attempts: 0).delete_all
            pending.update_all(check_at: nil) # rubocop:disable Rails/SkipsModelValidations
            show(status: :failed, external_error: words(reason, all.count(&:sent?), all.first&.part.to_i),
                 source_id: (all.last.external_id if whole?(all)))
          end
        end

        # Nobody comes for the reply any more, and nothing says why: its job was
        # lost, or came too often for nothing. One whose parts Settle looks after is
        # left to it.
        def given_up!
          self.class.locking(@thread) do
            all = keys
            if whole?(all) then known!
            elsif all.none?(&:check_at) && on_its_way?
              failed!(NotSent.new(all.any?(&:uncertain?) ? :unknown : :not_arrived, platform: title))
            end
            Promise.kept!(@message_id)
          end
        end

        # What was taken for a part of it is another reply's: somebody looks for
        # it again, and meanwhile it says "sent" as it did then.
        def open_again!
          self.class.locking(@thread) do
            shown = message || next
            shown.assign_attributes(status: :sent, source_id: nil, external_error: nil)
            shown.save!(validate: false) if shown.changed?
          end
        end

        def blocked(key)
          NotSent.new(:blocked, platform: title, reason: Parts.reason_of(key))
        end

        private

        # Whoever closed the conversation took the reply for one the buyer has, and
        # nobody looks there again. So it is open for the team once more, with the
        # person it was assigned to, when the message comes to say so and not each
        # time that is read anew. A conversation closed because its buyer was
        # blocked stays closed. It is locked before the message, as everywhere.
        def blocked!(key)
          conversation = Conversation.lock.find_by(id: Message.where(id: @message_id).select(:conversation_id))
          return unless failed!(blocked(key)) && conversation&.resolved? && !conversation.muted?

          conversation.update!(status: :open, ai_assignee: nil, waiting_since: conversation.waiting_since || Time.current)
        end

        def keys
          Inclamo::MarketplaceMessageKey.parts_of(@message_id).to_a
        end

        # The first part tells how many there are.
        def whole?(keys)
          keys.any? && keys.size == keys.first.part && keys.all?(&:sent?)
        end

        # Nil for one that was deleted, or whose conversation was: its messages go
        # some time later. There is nobody to tell.
        def message
          found = Message.lock.find_by(id: @message_id)
          found if found && !found.deleted && found.conversation
        end

        # The page says "sent", and there is no id of the platform to go with it.
        def on_its_way?
          shown = message
          shown.present? && !shown.failed? && shown.source_id.nil?
        end

        def arrived_as(keys)
          passed = keys.any? { |key| key.delivery == 'passed' } && keys.none?(&:waiting?)
          { source_id: keys.last.external_id, status: (:delivered if passed), external_error: nil }
        end

        # What became of it is said even where Chatwoot would not take the
        # message as it is. Answers whether that is new.
        def show(status:, external_error:, source_id: nil)
          shown = message || return
          shown.source_id = source_id if source_id
          shown.external_error = external_error if external_error != shown.external_error
          if status.nil? then shown.status = :sent if shown.failed?
          elsif !(shown.read? && status == :delivered) then shown.status = status
          end
          shown.changed? && shown.save!(validate: false)
        end

        def in_doubt(reason)
          NotSent.new(:unknown, platform: title, because: (reason if reason && NO_CAUSE.exclude?(reason.code)))
        end

        def words(reason, sent, total)
          partly = sent.positive? && sent < total
          return (reason || NotSent.new(:not_arrived, platform: title)).sentence(locale, zone: zone, on: @adapter) unless partly
          return reason.sentence(locale, rest: true, zone: zone, on: @adapter) if FINAL.include?(reason&.code)

          NotSent.new(:partly, platform: title, sent: sent, total: total, because: reason).sentence(locale, zone: zone, on: @adapter)
        end

        def title
          @adapter&.title(@thread&.site)
        end

        def locale
          account&.locale || I18n.default_locale
        end

        # The team's clock: the inbox's for its hours, else the account's. An inbox
        # nobody chose one for says "UTC", so that is no clock of theirs.
        def zone
          of_inbox = Inbox.where(id: Message.where(id: @message_id).select(:inbox_id)).where.not(timezone: 'UTC').pick(:timezone)
          names = [of_inbox, account&.reporting_timezone, account&.custom_attributes.to_h['timezone']]
          names.filter_map { |name| ActiveSupport::TimeZone[name.to_s] if name.present? }.first
        end

        def account
          @account ||= Account.find_by(id: Message.where(id: @message_id).select(:account_id))
        end
      end
    end
  end
end
