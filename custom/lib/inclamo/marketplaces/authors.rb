# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Which of the people who write in a shop's dialogs are the shop's own, on a
    # platform that does not say on whose side an author is (Adapter.author_roles?;
    # capability epicentr-order-comments). Everybody counts as the side the shop
    # talks to until one of two things tells better: a reply of ours stands on the
    # platform under a name, which is then that of the shop's key there, or an
    # administrator says of an author of a message whose he is. What a person said
    # last holds, whatever was derived; both hold for all dialogs of the shop and
    # for what is filed from then on.
    #
    # They are kept with the connection (`options`), each as { id, name,
    # replied_at, marked }: when a reply of ours left that is known to stand under
    # him, the first one of the present key where there is one, and what an
    # administrator said, where that still says something.
    class Authors
      OPTION = 'shop_authors'
      # An author as the platform names him.
      Author = Data.define(:id, :name)
      # One of those who wrote in a dialog, with the last message he has there.
      Writer = Data.define(:message_id, :name, :shop)

      OF_A_MESSAGE = "(messages.content_attributes #>> '{}')::jsonb -> 'inclamo_author'"

      def initialize(connection)
        @connection = connection
      end

      # The messages, those of the shop's own people as the shop's.
      def told(messages)
        return messages if platform_tells?

        ours = shops
        messages.map { |one| %i[buyer platform].include?(one.author) && ours.include?(one.author_id) ? one.with(author: :shop) : one }
      end

      # Those first that are likelier a reply of ours, of several with its words:
      # under a name our replies have with the present key or, where none is known,
      # by somebody who has not written as the other side.
      def own_first(messages)
        return messages if platform_tells? || messages.size < 2

        names = names_of_replies(Time.current)
        messages.partition { |one| names.any? ? names.include?(one.author_id) : !other_side?(one) }.flatten
      end

      # The names replies stand under that left with the same key as one that left at
      # `left_at`: the present one, or one before it. None where that is not known,
      # or where the platform tells whose an author is.
      def names_of_replies(left_at)
        return [] if platform_tells?

        kept.select { |entry| entry['replied_at'].present? && of_present_key?(replied_at(entry)) == of_present_key?(left_at) }.pluck('id')
      end

      # Whether a message is certainly no reply of ours that left at `left_at`: those
      # stand under another name, and its author writes to the shop as the other side.
      def anothers?(message, left_at)
        names = names_of_replies(left_at)
        names.any? && names.exclude?(message.author_id) && wrote_as_other_side?(message)
      end

      # Whether the author of a message has written, in whatever dialog of the shop,
      # as the side it talks to, and nothing has told since that he is the shop's.
      def other_side?(message)
        !platform_tells? && shops.exclude?(message.author_id) && wrote_as_other_side?(message)
      end

      # A reply of ours that left at `left_at` stands on the platform under the
      # author of this Delivery or RemoteMessage.
      def learn!(reply, left_at)
        author = Author.new(id: reply.author_id, name: reply.author_name)
        return if platform_tells? || author.id.blank? || known?(author, left_at)

        change(author) { |entry| entry.merge('replied_at' => [entry['replied_at'], left_at.utc.iso8601(6)].compact.max) }
      end

      # What an administrator says of him. A mark that is taken back where nothing
      # else told that he is the shop's leaves nothing: a reply of ours may tell it
      # yet.
      def mark!(author, shop)
        change(author) { |entry| entry.merge('marked' => shop) if shop || entry['replied_at'].present? }
      end

      # The author of a message that was filed from the platform, or nil.
      def of_message(message_id)
        return if platform_tells?

        filed = Inclamo::MarketplaceMessageKey.received.where(thread_id: @connection.threads.select(:id), chatwoot_message_id: message_id)
        author = written(filed).first&.last
        Author.new(id: author['id'], name: author['name']) if author
      end

      # Those who wrote in a dialog, the first one first, or nil where the platform
      # says whose they are.
      def in_dialog(thread)
        return if platform_tells?

        ours = shops
        written(thread ? thread.message_keys.received : Inclamo::MarketplaceMessageKey.none).group_by { |_, author| author['id'] }.map do |id, all|
          Writer.new(message_id: all.last.first, name: all.filter_map { |_, author| author['name'] }.last || id, shop: ours.include?(id))
        end
      end

      private

      def platform_tells?
        Marketplaces.adapter_class(@connection.platform)&.author_roles? != false
      end

      # As they are now, and not when the record was read: somebody may have said
      # something since.
      def kept
        @kept ||= Array(Inclamo::MarketplaceConnection.where(id: @connection.id).pick(:options).to_h[OPTION])
      end

      def shops
        kept.select { |entry| entry.fetch('marked') { entry['replied_at'].present? } }.pluck('id').to_set
      end

      def replied_at(entry)
        Time.zone.parse(entry['replied_at'])
      end

      def of_present_key?(time)
        time >= @connection.key_entered_at
      end

      # Whether a reply that left at `left_at` tells nothing new of him.
      def known?(author, left_at)
        entry = kept.find { |one| one['id'] == author.id && one['replied_at'].present? }
        entry.present? && (of_present_key?(replied_at(entry)) || !of_present_key?(left_at))
      end

      # The message itself, where it is filed, says nothing of who wrote it.
      def wrote_as_other_side?(message)
        others = Inclamo::MarketplaceMessageKey.received.where(thread_id: @connection.threads.select(:id)).where.not(external_id: message.external_id)
        Message.incoming.where(id: others.select(:chatwoot_message_id)).exists?(["#{OF_A_MESSAGE} ->> 'id' = ?", message.author_id])
      end

      # [[id of the message, its author]], in the order they were written.
      def written(keys)
        messages = Message.where(id: keys.select(:chatwoot_message_id)).where("#{OF_A_MESSAGE} ->> 'id' IS NOT NULL")
        messages.order(:created_at, :id).pluck(:id, Arel.sql(OF_A_MESSAGE))
      end

      # The block answers what is kept of him from now on, or nil for nothing.
      def change(author)
        @kept = nil
        @connection.with_lock do
          options = @connection.options.to_h
          entries = Array(options[OPTION])
          entry = entries.find { |one| one['id'] == author.id } || { 'id' => author.id }
          changed = yield(entry.merge('name' => author.name || entry['name']))
          @connection.update!(options: options.merge(OPTION => [*entries.without(entry), changed].compact))
        end
      end
    end
  end
end
