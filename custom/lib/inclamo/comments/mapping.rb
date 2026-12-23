# frozen_string_literal: true

module Inclamo
  module Comments
    # Where a comment's ids live in Chatwoot (capability social-comments). The
    # one place that writes or reads them: every other part of the section goes
    # through these methods.
    #
    # - A connected account of a platform has one API inbox
    #   (Inclamo::CommentAccount#inbox), with the members of its Page's inbox. It
    #   has no webhook URL: the helpdesk itself publishes its replies.
    # - A commenter is a contact by the platform's id: the comments inbox's
    #   contact inbox has it as its source_id. When the Page's inbox knows a
    #   person by the same id, that contact is taken.
    # - A commenter under one post is a thread (Inclamo::CommentThread) with one
    #   conversation. Its custom_attributes carry inclamo_channel =
    #   "facebook_comment", "instagram_comment" or "tiktok_comment" from creation.
    #   Whether a conversation holds comments is decided by its inbox, not by that
    #   editable attribute.
    # - A comment's message is named by Inclamo::Comment#message_id, a published
    #   reply or a private message by Inclamo::CommentAction#message_id. The
    #   messages' content_attributes repeat our ids (COMMENT_ATTRIBUTE,
    #   ACTION_ATTRIBUTE) for the dashboard only and are never read back here.
    # - The direct conversation a private message went to names the comment's
    #   conversation in its additional_attributes (COMMENT_CONVERSATION); the
    #   comment names the message there (Inclamo::Comment#direct_message).
    module Mapping
      CHANNEL_ATTRIBUTE = 'inclamo_channel'
      COMMENT_ATTRIBUTE = 'inclamo_comment_id'
      ACTION_ATTRIBUTE = 'inclamo_comment_action_id'
      COMMENT_CONVERSATION = 'inclamo_comment_conversation'
      # Replies of the store to its own replies, one above another: a circle ends here.
      LEVELS = 100

      module_function

      # --- inbox ----------------------------------------------------------

      # The API inbox of an account whose comments are turned on, saved on it,
      # with the members of the Page's inbox. A TikTok account has none: its inbox
      # starts with the administrators, who choose the others.
      def create_inbox!(comment_account)
        account = comment_account.account
        name = I18n.t('inclamo.comments.mapping.inbox_name', name: comment_account.name.presence || comment_account.external_id, locale: locale(account))
        comment_account.transaction do
          channel = Channel::Api.create!(account: account, hmac_mandatory: true,
                                         additional_attributes: { CHANNEL_ATTRIBUTE => comment_account.platform_rules.channel })
          inbox = account.inboxes.create!(name: name.first(255), channel: channel)
          members = comment_account.direct_inbox&.inbox_members&.pluck(:user_id)
          members = account.administrators.pluck(:id) if comment_account.platform == TIKTOK
          inbox.add_members(members) if members.present?
          comment_account.update!(inbox: inbox)
          inbox
        end
      end

      # Whether the inbox carries a platform's comments, on now or before.
      def comments_inbox?(inbox)
        return false unless inbox && inbox.channel_type == 'Channel::Api'

        Inclamo::CommentAccount.exists?(inbox_id: inbox.id)
      end

      # The account of a comments inbox, whatever its state, or nil.
      def account_for(inbox)
        return unless inbox && inbox.channel_type == 'Channel::Api'

        Inclamo::CommentAccount.find_by(inbox_id: inbox.id)
      end

      # --- conversation ---------------------------------------------------

      def comment_conversation?(conversation)
        conversation.present? && comments_inbox?(conversation.inbox)
      end

      def thread_for(conversation)
        Inclamo::CommentThread.find_by(conversation_id: conversation.id) if conversation
      end

      # The thread of a commenter under a post, with its conversation, made with
      # the contact when there is none. One at a time per account: two
      # deliveries of a person's first comment make one conversation. A
      # conversation somebody deleted is made anew.
      def find_or_create_thread!(post, author_id:, author_name: nil)
        author_id = author_id.to_s
        raise ArgumentError, 'invalid commenter id' unless author_id.match?(Client::ID_FORMAT)

        comment_account = post.comment_account
        raise ArgumentError, 'the account has no comments inbox' unless comment_account.inbox_id

        comment_account.with_lock do
          thread = post.threads.find_by(author_id: author_id) || create_thread!(post, author_id, author_name)
          thread.update!(conversation: create_conversation!(thread)) if thread.conversation_id.nil?
          thread
        end
      end

      # --- message --------------------------------------------------------

      # The comment a message of a comments conversation is, somebody else's or
      # the connected account's own; nil for any other message.
      def comment_for(message)
        Inclamo::Comment.find_by(message_id: message.id) if message&.id
      end

      # The comment a team member's message answers: the one chosen in the
      # thread, else the commenter's last one still under the post. Nil when
      # there is none. A chosen reply of the store stands for the comment it
      # answers. Raises NotAllowed when what was chosen stands for no comment:
      # the reply is public, so it does not go under another one.
      def answered_comment(message)
        thread = thread_for(message.conversation)
        return unless thread

        chosen = message.content_attributes.to_h.with_indifferent_access[:in_reply_to]
        return thread.last_comment if chosen.blank?

        comment = thread.comments.find_by(message_id: chosen)
        return comment if comment && !comment.own?

        replied = thread.comments.joins(:actions).find_by(inclamo_comment_actions: { kind: Inclamo::CommentAction::PUBLIC_REPLY, message_id: chosen })
        replied || parent_of(comment) || raise(NotAllowed, :no_comment_chosen)
      end

      # The message of the comment that a reply written now answers when none was
      # chosen: a comment that comes before it is sent must not take its place.
      def last_comment_message_id(conversation)
        thread_for(conversation)&.last_comment&.message_id if comments_inbox?(conversation&.inbox)
      end

      # What the message of a comment carries beside its text.
      def comment_message_attributes(comment)
        { source_id: comment.external_id, content_attributes: { COMMENT_ATTRIBUTE => comment.id } }
      end

      # The content_attributes of a message the action published or sent; one
      # that began as the AI agent's says so (Inclamo::Comments::Agent).
      def action_message_attributes(action)
        { COMMENT_ATTRIBUTE => action.comment_id, ACTION_ATTRIBUTE => action.id }.merge(Agent.message_attributes(action))
      end

      # --- the direct conversation ------------------------------------------

      # The Page's inbox conversation a private message was written into opens
      # the comment's conversation from now on.
      def link_direct_conversation!(direct_conversation, thread)
        return unless thread.conversation

        direct_conversation.update!(
          additional_attributes: direct_conversation.additional_attributes.to_h.merge(COMMENT_CONVERSATION => thread.conversation.display_id)
        )
      end

      # The account's language when the overlay has the section's words in it, else English.
      def locale(account)
        code = account&.locale.to_s.tr('-', '_')
        [code, code.split('_').first].uniq.each do |one|
          next if one.blank? || I18n.available_locales.exclude?(one.to_sym)
          return one.to_sym if I18n.exists?('inclamo.comments.mapping.inbox_name', one.to_sym)
        end
        :en
      end

      # The comment a reply of the store answers, past other replies of the store.
      def parent_of(comment)
        LEVELS.times do
          return comment unless comment&.own?

          around = comment.post.comments
          comment = around.find_by(reply_external_id: comment.external_id) ||
                    (around.find_by(external_id: comment.parent_external_id) if comment.parent_external_id)
        end
        nil
      end

      def create_thread!(post, author_id, author_name)
        post.threads.create!(account_id: post.account_id, author_id: author_id, contact_inbox: contact_inbox_for!(post.comment_account, author_id, author_name))
      end

      def create_conversation!(thread)
        contact_inbox = thread.contact_inbox
        Conversation.create!(
          account_id: thread.account_id, inbox_id: contact_inbox.inbox_id, contact_id: contact_inbox.contact_id, contact_inbox_id: contact_inbox.id,
          custom_attributes: { CHANNEL_ATTRIBUTE => thread.platform_rules.channel }
        )
      end

      def contact_inbox_for!(comment_account, author_id, author_name)
        existing = ContactInbox.find_by(inbox_id: comment_account.inbox_id, source_id: author_id)
        return existing if existing

        direct = ContactInbox.find_by(inbox_id: comment_account.direct_inbox_id, source_id: author_id) if comment_account.direct_inbox_id
        contact = direct&.contact || comment_account.account.contacts.create!(name: commenter_name(comment_account, author_name))
        ContactInbox.create!(contact: contact, inbox_id: comment_account.inbox_id, source_id: author_id)
      end

      def commenter_name(comment_account, author_name)
        author_name.to_s.strip.first(255).presence ||
          I18n.t("inclamo.comments.mapping.commenter_name.#{comment_account.platform}", locale: locale(comment_account.account))
      end
      private_class_method :parent_of, :create_thread!, :create_conversation!, :contact_inbox_for!, :commenter_name
    end
  end
end
