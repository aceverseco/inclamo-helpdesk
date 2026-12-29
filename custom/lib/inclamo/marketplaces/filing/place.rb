# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # The conversation of a dialog while messages are put into it, in the
      # transaction of Filing. One record of it is used throughout, and it is
      # saved before the first message: Rails tells what became of a record once
      # and in the order they were saved, and Chatwoot's callbacks of a message
      # go by the state of the conversation.
      class Place
        # For the dashboard's filters and the merchant's rules, as TikTok Shop's
        # conversations have it. Nothing here decides by it.
        CHANNEL_ATTRIBUTE = 'inclamo_channel'
        SEEN = %i[agent_last_seen_at assignee_last_seen_at].freeze

        # Chatwoot takes the message it was told of last for the latest one, and
        # what is read late may be older than a reply. `before` is what the
        # conversation had until then. Where a buyer was `heard`, it is now that
        # something happened, as in an inbox that has every message at once: after
        # an outage his question is not to be resolved as one nobody has touched
        # for days.
        def self.keep_latest_activity(conversation, before, heard:)
          written_at = Message.unscoped.where(conversation_id: conversation.id).maximum(:created_at)
          latest = [written_at, before, (Time.current if heard)].compact.max
          # rubocop:disable Rails/SkipsModelValidations
          Conversation.where(id: conversation.id, last_activity_at: ...latest).update_all(last_activity_at: latest) if latest
          # rubocop:enable Rails/SkipsModelValidations
        end

        # `conversation` is locked, or nil until #open makes one.
        def initialize(thread, form, keys, conversation = nil)
          @thread = thread
          @form = form
          @keys = keys
          @conversation = conversation
          @active_at = conversation&.last_activity_at
          @handed_over = false
          @heard = false
        end

        # A conversation that begins with the first of `fresh`, and shows `past`
        # above it as seen. `answered`: the shop has answered on the platform.
        # `line`: what the helpdesk says above all of it, or nil.
        def open(contact_inbox, past, fresh, answered:, line: nil)
          channel = Marketplaces.adapter_class(@thread.connection.platform).channel(@thread.site)
          @conversation = Conversation.new(
            account: contact_inbox.inbox.account, inbox: contact_inbox.inbox, contact: contact_inbox.contact, contact_inbox: contact_inbox,
            created_at: fresh.first.at, custom_attributes: { CHANNEL_ATTRIBUTE => channel }, **SEEN.index_with(past.last&.at)
          )
          begin_with_the_team if answered
          @conversation.save!
          @thread.update!(conversation_id: @conversation.id, buyer_id: contact_inbox.source_id, untold: true)
          Past.new(@conversation, @form, @keys).begin_with(line, before: (past.first || fresh.first).at) if line
          write_past(past)
        end

        # Before new messages go into a conversation that was there.
        def take_up(fresh, answered:)
          give_to_the_team(fresh) if answered
          first = fresh.find { |entry| @form.type(entry) == :incoming }
          show_as_unread(first.at) if first
        end

        def write_past(entries)
          Past.new(@conversation, @form, @keys).write(entries)
        end

        # As a message comes into any inbox, with all that follows from it. Text
        # from the platform is nobody's template, so Liquid leaves it alone.
        def add(entry, files)
          message = message_for(entry, @form.attributes(entry, files))
          files.filter_map(&:last).each do |copy|
            message.attachments.new(account_id: message.account_id, file_type: helpers.file_type(copy.content_type), file: copy)
          end
          message.define_singleton_method(:liquid_content_processed?) { true }
          message.save!
          @heard = true if message.incoming?
          @keys.filed!(entry, message.id, untold: true)
        end

        # The line for a message that is passed over; answers its id.
        def say_passed_over(entry)
          message = message_for(entry, @form.passed_over(entry))
          message.save!(validate: false)
          message.id
        end

        # Once all of it is saved.
        def announce
          @conversation.dispatch_bot_handoff_event if @handed_over
          self.class.keep_latest_activity(@conversation, @active_at, heard: @heard)
        end

        private

        def message_for(entry, attributes)
          sender = @conversation.contact if attributes[:message_type] == :incoming
          Message.new(account: @conversation.account, inbox: @conversation.inbox, conversation: @conversation, sender: sender,
                      created_at: entry.at, **attributes)
        end

        # Chatwoot begins a conversation of an inbox with a bot as Pending, and
        # the AI agent would answer a buyer the shop has answered.
        def begin_with_the_team
          @conversation.define_singleton_method(:determine_conversation_status) { self.status = contact.blocked? ? :resolved : :open }
        end

        # The shop has answered on the platform: the AI agent stops. Nobody
        # begins to wait by that, so `waiting_since` stays as it is, unlike with
        # Chatwoot's own `bot_handoff!`. A resolved conversation that the buyer
        # takes up again in the same reading would otherwise go to the AI agent.
        def give_to_the_team(fresh)
          pending = @conversation.pending?
          return unless pending || taken_up_by_the_bot?(fresh)

          @handed_over = pending
          @conversation.ai_assignee = nil
          @conversation.status = :open
          # What else may be wrong with it keeps no message out.
          @conversation.save!(validate: false)
        end

        def taken_up_by_the_bot?(fresh)
          @conversation.resolved? && !@conversation.muted? && @conversation.inbox.active_bot? &&
            fresh.any? { |entry| @form.type(entry) == :incoming }
        end

        # What a buyer wrote before somebody last looked, and what we read only
        # after that, was not seen.
        # rubocop:disable Rails/SkipsModelValidations
        def show_as_unread(written_at)
          seen = SEEN.select { |column| @conversation[column] && @conversation[column] >= written_at }
          @conversation.update_columns(seen.index_with(written_at - Timeline::GAP)) if seen.any?
        end
        # rubocop:enable Rails/SkipsModelValidations

        def helpers
          @helpers ||= Object.new.extend(FileTypeHelper)
        end
      end
    end
  end
end
