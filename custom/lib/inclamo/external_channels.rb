# frozen_string_literal: true

module Inclamo
  # Inboxes whose conversations live on another platform (capability
  # external-channels): TikTok Shop, the marketplaces. Chatwoot sees each as an
  # ordinary API inbox, so every place where such an inbox behaves otherwise
  # asks here and names no platform: where a reply leaves, the public inbox
  # API, the Orders section, matching with the store's customers, the AI
  # agent's rights over orders, the channel the AI agent is told, a reply of
  # the AI agent that did not leave, starting a conversation, the pages a
  # conversation's messages are shown by, deleting the inbox.
  #
  # An inbox belongs to an external channel by the connection stored for it,
  # never by an attribute: those of a conversation, a contact and an inbox can
  # be edited by an agent and through the API.
  #
  # A provider answers for one platform or a family of them:
  #   for_inbox(inbox)  the inbox's entry, or nil when it is not the provider's;
  #   buyer?(contact)   whether the contact writes in one of its inboxes.
  # An entry answers for one inbox:
  #   platform               the platform's name;
  #   channel(conversation)  the channel the AI agent is told;
  #   send_service           the class that sends a reply (`new(message:).perform`);
  #   store_refusal          the error that refuses the connected store's orders;
  #   panel_state            the state of the Orders section instead of the store's;
  #   panel(conversation)    what the section shows beside that state, as { key =>
  #                          value }; an entry that has nothing need not answer;
  #   ai_facts(conversation) what the AI agent is told of the conversation beside
  #                          the channel, likewise;
  #   allows?(what)          whether the platform lets the helpdesk do it by
  #                          itself or first: :greeting, :out_of_office,
  #                          :auto_resolve (the account's automatic texts),
  #                          :survey, :start_conversation;
  #   answers_read_later?    whether an answer the shop gives on the platform is
  #                          read here some time after it was given, so that
  #                          reports go by the platform's times (AnswerTimes); an
  #                          entry that is told of it at once need not answer;
  #   one_contact?           whether everybody who writes there is one contact, so
  #                          that none of them can be muted alone; an entry whose
  #                          buyers are contacts of their own need not answer;
  #   reply_written!(message)  a reply was written, or Retry was pressed: its job
  #                          is about to be queued, and may be lost; an entry that
  #                          does not look after it need not answer;
  #   inbox_deleted!         what is due before the inbox is deleted.
  module ExternalChannels
    # By name, so that a code reload leaves no stale class here.
    PROVIDERS = %w[Inclamo::TiktokShop::ExternalChannel Inclamo::Marketplaces::ExternalChannel].freeze

    module_function

    # The entry of an external channel's inbox, connected now or before, or
    # nil. An inbox of another type than Chatwoot's API one costs no query.
    def for(inbox)
      return unless inbox && inbox.channel_type == 'Channel::Api'

      providers.each do |provider|
        entry = provider.for_inbox(inbox)
        return entry if entry
      end
      nil
    end

    def of_conversation(conversation)
      self.for(conversation&.inbox)
    end

    # What the entry adds to one of the shared answers: `what` is :panel or
    # :ai_facts.
    def add(entry, what, conversation)
      entry.respond_to?(what) ? entry.public_send(what, conversation) : {}
    end

    def answers_read_later?(inbox)
      entry = self.for(inbox)
      entry.respond_to?(:answers_read_later?) && entry.answers_read_later?
    end

    def one_contact?(inbox)
      entry = self.for(inbox)
      entry.respond_to?(:one_contact?) && entry.one_contact?
    end

    # In the transaction that saves the reply, so it is quick and never fails.
    def reply_written!(message)
      entry = self.for(message.inbox)
      entry.reply_written!(message) if entry.respond_to?(:reply_written!)
    end

    # Whether the contact is a buyer of an external channel, in any inbox.
    def buyer?(contact)
      return false unless contact&.id

      providers.any? { |provider| provider.buyer?(contact) }
    end

    def providers
      PROVIDERS.map(&:constantize)
    end
  end
end
