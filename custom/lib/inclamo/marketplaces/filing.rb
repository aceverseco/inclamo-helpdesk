# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Files what a dialog on a marketplace holds in its conversation (capability
    # marketplace-inbound). Called by Poll for one dialog at a time, outside any
    # transaction.
    #
    # Everything one reading brought goes in at once: the files are copied
    # first, then one transaction writes the messages with their keys, and only
    # after the last of them does Chatwoot tell anybody. So a process that stops
    # leaves all or nothing, and the AI agent gets no turn for a question the
    # shop has answered already. The shop's row is locked first, then the
    # conversation, then the dialog: another reading, a reply of ours and a
    # deletion each wait their turn, and find the keys.
    #
    # What was written before the shop was connected, or while it was
    # disconnected, is past: it goes in quietly (Past), and opens nothing. What is
    # here already and was corrected on the platform gets its new text
    # (Corrections).
    class Filing
      # How much of a dialog's past its conversation begins with.
      PAST_SHOWN = 20
      # Nothing is wrong with a message whose filing ended in one of these.
      NOT_THE_MESSAGE = [ActiveRecord::ConnectionNotEstablished, ActiveRecord::QueryAborted, ActiveRecord::TransactionRollbackError,
                         ActiveRecord::RecordNotUnique].freeze

      # thread    the dialog's row (Inclamo::MarketplaceThread);
      # messages  [RemoteMessage], oldest first: all that was written since the
      #           last message filed here, or a month back where the dialog has
      #           no conversation or a message is being tried. Some of them may be
      #           filed already;
      # buyer     Buyer, or nil where the platform did not name one this time.
      #
      # Answers
      #   true   nothing of `messages` is left to be filed: each has its key and
      #          its latest text, or needs none;
      #   false  one of them could not be filed and is to be tried again;
      #   :more  copying the files took the time there was, another worker is at
      #          this dialog, or a reply of ours is on its way and may be one of
      #          them: the rest is for the next reading;
      #   nil    the shop was stopped meanwhile.
      def self.call(thread, messages:, buyer:)
        new(thread, messages, buyer).call
      end

      def initialize(thread, messages, buyer)
        @thread = thread
        @messages = messages
        @buyer = buyer
        @connection = thread.connection
        @adapter = Marketplaces.adapter_class(@connection.platform)
        @keys = Keys.new(thread, @connection)
        @now = Time.current
        @failed = []
      end

      def call
        return :more unless Untold.tell(@thread)

        # Our own replies among them get their ids first, and count as filed.
        own = Sending::OwnReplies.new(@thread, @adapter)
        own.read_back!(@messages)
        return :more if own.on_its_way?(@messages)

        # After them, as they tell who of the authors is the shop's own.
        @messages = Authors.new(@connection).told(@messages)
        entries = self.entries
        entries.all? { |entry| entry.settled? && !entry.corrected? } ? nothing_new : copy_and_file(entries)
      end

      private

      def copy_and_file(entries)
        Files.copy(@connection, to_copy(entries)) do |files|
          @files = files
          filed = @connection.while_connected { file }
          @place&.announce unless filed.nil?
          filed && files.left_from ? :more : filed
        end
      end

      def nothing_new
        @keys.forget_gone!(@messages)
        true
      end

      def entries(messages = @messages)
        Timeline.new(messages, @keys.of(messages), @now).entries
      end

      def new_here?(entry)
        entry.at >= @connection.started_at
      end

      def opens?(entry)
        !entry.settled? && new_here?(entry) && !entry.unreadable && @adapter.opens_conversation?(entry.message)
      end

      # New, and not to be read.
      def broken?(entry)
        entry.unreadable && !entry.settled? && new_here?(entry)
      end

      # The new messages somebody wrote; a file of any other stays a line.
      def to_copy(entries)
        first = @thread.conversation_id ? 0 : entries.index { |entry| opens?(entry) } || entries.size
        entries.drop(first).select { |entry| !entry.settled? && new_here?(entry) && form.type(entry) != :activity }
      end

      def words
        @words ||= Words.new(@connection.account, @adapter, @thread.site)
      end

      def form
        @form ||= Form.new(words, @adapter.counterpart)
      end

      # In the transaction, with the shop's row locked.
      def file
        standing = locked_conversation
        corrected, entries = still_to_file.partition(&:corrected?)
        Corrections.new(@thread, form, @keys, @adapter).write(corrected)
        # Also by a message that is left for the next reading: the AI agent is not
        # to answer in between.
        @answered = entries.any? { |entry| !entry.settled? && new_here?(entry) && entry.from_shop? }
        entries = up_to_the_left(entries)
        standing ? go_on(standing, entries) : begin_anew(entries)
        pass_over_or_leave
      end

      # The conversation goes first: whoever deletes it holds it, and then asks
      # for the dialog. One whose contact is gone is being deleted itself.
      def locked_conversation
        id = Inclamo::MarketplaceThread.where(id: @thread.id).pick(:conversation_id)
        conversation = Conversation.lock.find_by(id: id) if id
        @thread.lock!
        conversation if conversation && @thread.conversation_id == conversation.id && conversation.contact && conversation.contact_inbox
      end

      # Read anew behind the locks. The buyer may have been erased since the
      # platform was asked; nothing from before that comes back.
      def still_to_file
        entries(unerased).select { |entry| !entry.settled? || entry.unsaid? || entry.corrected? }
      end

      def up_to_the_left(entries)
        left_from = @files.left_from&.external_id
        entries.take_while { |entry| entry.external_id != left_from }
      end

      def unerased
        erased_at = @thread.erased_at
        erased_at ? @messages.select { |one| one.written_at.nil? || one.written_at > erased_at } : @messages
      end

      def go_on(standing, entries)
        fresh, past = entries.reject(&:settled?).partition { |entry| new_here?(entry) }
        other_side.learn!(standing.contact)
        @place = Place.new(@thread, form, @keys, standing)
        @place.take_up(fresh, answered: @answered)
        @place.write_past(past)
        put_in(fresh)
      end

      # The first new message of somebody's opens the conversation. Until there
      # is one, nothing gets a key: a notice of the platform's system comes in
      # later as part of the past. Only what cannot be read is tried meanwhile.
      def begin_anew(entries)
        first = entries.index { |entry| opens?(entry) } || entries.size
        before = entries.first(first)
        broken = before.select { |entry| broken?(entry) }
        open_with(before - broken, entries.drop(first).reject(&:settled?)) if first < entries.size
        broken.each { |entry| @failed << [entry, nil] }
      end

      # A conversation needs one message that is in it.
      def open_with(past, fresh)
        ActiveRecord::Base.transaction(requires_new: true) do
          shown = past.last(PAST_SHOWN)
          @place = Place.new(@thread, form, @keys)
          @place.open(other_side.contact_inbox!, shown, fresh, answered: @answered, line: (words.opening(@thread.subject_id) unless with_buyers?))
          @keys.left_out!(past - shown)
          put_in(fresh)
          next if @failed.size < fresh.size

          @place = nil
          raise ActiveRecord::Rollback
        end
        @thread.reload unless @place
      end

      def other_side
        return OtherSide.new(@connection.inbox, words, OtherSide::SERVICE, nil) unless with_buyers?

        OtherSide.new(@connection.inbox, words, @buyer&.key || @thread.buyer_id || @thread.external_id, @buyer)
      end

      def with_buyers?
        @adapter.counterpart == :buyer
      end

      # Each in a savepoint, so that one that fails costs itself.
      def put_in(entries)
        entries.each do |entry|
          next @failed << [entry, nil] if entry.unreadable

          ActiveRecord::Base.transaction(requires_new: true) { @place.add(entry, @files.of(entry)) }
        rescue *NOT_THE_MESSAGE
          raise
        rescue StandardError => e
          @failed << [entry, e]
        end
      end

      # Answers whether nothing is left to be tried.
      def pass_over_or_leave
        passed_over, left = @failed.partition { |entry, error| @keys.failed!(entry, error) }
        passed_over.map(&:first).each do |entry|
          line = @place&.say_passed_over(entry)
          @keys.passed_over!(entry, line, untold: line.present?)
        end
        @keys.forget_gone!(@messages)
        left.empty?
      end
    end
  end
end
