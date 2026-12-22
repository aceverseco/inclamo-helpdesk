# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # The comment events of one account out of one webhook (EventsJob). A
      # comment written for the first time goes to Receive with what the event
      # says of it. An event about an older comment the helpdesk does not hold
      # yet, or one without its author, has the comment read from the platform.
      class Webhook
        def initialize(platform, entry)
          @platform = platform
          @entry = entry
          @strategy = Receiving.for(platform)
        end

        # Answers the changes that could not be taken now and are to be tried
        # again. Those of an account whose comments are not received are counted
        # and dropped.
        def call
          changes = Array(@entry['changes'])
          @account = Inclamo::CommentAccount.receiving(@platform).find_by(external_id: @entry['id'].to_s)
          return changes.reject { |change| taken?(change) } if @account

          Inclamo::CommentAccount.count_dropped!(@platform, @entry['id'], changes.size)
          []
        end

        private

        # The error's class only: its message may quote what a person wrote.
        def taken?(change)
          take(change) != :in_flight
        rescue StandardError => e
          Receiving.log(:warn, "an event of #{@platform} account #{@account.external_id} was not taken: #{e.class.name}")
          false
        end

        def take(change)
          event = @strategy.change(@entry, change)
          return :ignored unless event

          known = Inclamo::Comment.known(@platform, event.comment.external_id)
          case event.kind
          when :written then receive(event.comment.author_id ? event.comment : read(event.comment), event.post)
          when :changed then known ? Follow.seen(known, event.comment) : receive(read(event.comment), event.post)
          when :removed then Follow.removed(known) if known
          end
        end

        def receive(comment, post)
          Receive.new(@account, comment, post: post, source: 'webhook').call if comment
        end

        # The comment as the platform has it, with what only the event told; nil
        # when it is gone or may not be read.
        def read(told)
          comment = @account.client.comment(told.external_id, post_id: told.post_external_id)
          %i[post_external_id parent_external_id ad_id original_post_id].each { |field| comment[field] ||= told[field] }
          comment
        rescue Error::Refused => e
          Receiving.log(:info, "comment #{told.external_id} could not be read: #{e.class.name}")
          nil
        end
      end
    end
  end
end
