# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The reply time, the hours and the conversation settings a storefront chat
    # starts with where Chatwoot's defaults do not suit a store that has just
    # been given its helpdesk: the widget says "Typically replies in a day"
    # instead of "in a few minutes", business hours are on (Chatwoot's own week,
    # Monday to Friday from 9 to 17, in the store's time zone), and the shopper
    # has no button that ends the conversation. The look, the greeting and voice
    # are WebsiteInbox's, and a chat made before is never given them. All of
    # them are the team's to change.
    module StorefrontChatSettings
      module_function

      def of_channel
        { reply_time: 'in_a_day', end_conversation: false }
      end

      # The hours are the store's, so they stay off while nobody gave the
      # account's time zone.
      def of_inbox(account)
        zone = account.custom_attributes.to_h['timezone']
        return {} unless TZInfo::Timezone.all_identifiers.include?(zone)

        { working_hours_enabled: true, timezone: zone }
      end

      # For a chat made before these settings (StorefrontSettingsReport): gives
      # it those its team left at Chatwoot's defaults, and leaves the others as
      # they are. The hours only where the account's AI agent answers in the
      # inbox, so that its widget is online at any hour: elsewhere it would
      # begin to say "We are away" outside them while the team is there and
      # answers. Answers the names of the columns it changed.
      def complete!(inbox)
        channel = inbox.channel
        channel.reply_time = of_channel[:reply_time] if default?(channel, 'reply_time')
        channel.end_conversation = false if default?(channel, 'feature_flags')
        inbox.assign_attributes(of_inbox(inbox.account)) if default_hours?(inbox) && WebsiteWidget::Voice.connection_for(inbox)
        changed = channel.changed + inbox.changed
        Inbox.transaction do
          channel.save!
          inbox.save!
        end
        changed
      end

      def default?(record, column)
        record[column] == record.class.column_defaults[column]
      end

      # Hours that are off but were edited are the team's too.
      def default_hours?(inbox)
        open_day = { closed_all_day: false }
        default?(inbox, 'working_hours_enabled') && default?(inbox, 'timezone') &&
          OutOfOffisable::DEFAULT_WORKING_HOURS.all? { |day| inbox.working_hours.exists?(open_day.merge(day)) }
      end
    end
  end
end
