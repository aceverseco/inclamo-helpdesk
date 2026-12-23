# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # The message a comment is in its conversation: an incoming one of the
      # commenter, or an outgoing one of the store for a reply written in the
      # platform's own app. What the helpdesk adds to the comment's own words is in the
      # account's language (inclamo.comments.receiving).
      #
      # A comment under somebody else's shows which one it answers. A comment of
      # the same conversation is quoted by Chatwoot; one of another person is only
      # named by its conversation, because a copy of its text here would outlive
      # its deletion there.
      module Display
        # The attributes a message keeps when its text changes or goes. A
        # translation of the old text goes with it.
        KEPT = [Mapping::COMMENT_ATTRIBUTE, Mapping::ACTION_ATTRIBUTE, 'in_reply_to', 'in_reply_to_external_id', 'external_echo'].freeze
        # What a comment holds beside its text, by the beginning of Meta's word for it.
        ATTACHMENTS = { 'photo' => :photo, 'video' => :video, 'sticker' => :sticker, 'animated' => :animation }.freeze
        QUOTE_LENGTH = 200
        # On the message of a comment the store deleted, which keeps its text: the
        # reply box does not name it as the one a reply answers.
        GONE = 'inclamo_comment_deleted'

        module_function

        # Writes the comment into its thread's conversation. `parent` is the
        # comment it stands under, when the helpdesk has it.
        def show!(comment, parent)
          conversation = comment.thread.conversation
          at = time_in(conversation, comment)
          attributes = Mapping.comment_message_attributes(comment)
          if parent&.message && parent.message.conversation_id == conversation.id
            attributes[:content_attributes] = attributes[:content_attributes].merge('in_reply_to' => parent.message_id)
          elsif comment.parent_external_id.present?
            # A moment before the comment, so that it stands above it.
            build(conversation, :activity, answers(parent, conversation), at - 0.001.seconds).save!
          end
          comment.update!(message: write!(comment, conversation, at, attributes))
        end

        # Brings the message in line with the comment after an edit or a
        # deletion. A reply that was deleted in the helpdesk stays as Chatwoot
        # left it.
        def refresh!(comment)
          message = comment.message
          return if message.nil? || (comment.own? && message.deleted)

          attributes = message.content_attributes.slice(*KEPT)
          attributes['deleted'] = true if comment.deleted_by_author?
          attributes[GONE] = true if comment.deleted_by_store?
          message.update!(content: content(comment), content_attributes: attributes)
        end

        # Whether the comment's text is in a conversation now: it is not after
        # somebody deleted the conversation, and must not come back then.
        def shown?(comment)
          comment.message.present? && comment.message.conversation_id == comment.thread&.conversation_id
        end

        def content(comment)
          locale = Mapping.locale(comment.account)
          return line(:deleted, locale) if comment.deleted_by_author?

          attachment = ATTACHMENTS.find { |type, _line| comment.attachment_type.to_s.start_with?(type) }&.last
          said = [comment.text, (line("attachment.#{attachment}", locale) if attachment)].compact
          said = [line(:empty, locale)] if said.empty?
          said << line(:edited, locale) if comment.edited_at
          said << line(:deleted_by_store, locale) if comment.deleted_by_store?
          said.join("\n\n")
        end

        def answers(parent, conversation)
          locale = Mapping.locale(conversation.account)
          return line('answers.store', locale, text: parent.text.squish.truncate(QUOTE_LENGTH)) if parent&.own? && parent.text.present?
          return line('answers.conversation', locale, id: parent.message.conversation.display_id) if parent&.message

          line('answers.other', locale)
        end

        # Meta tells whole seconds, and a conversation is ordered by the time of
        # its messages alone: one of the same second stands after what is there.
        def time_in(conversation, comment)
          at = [comment.written_at, Time.current].compact.min
          last = conversation.messages.where(created_at: at...(at + 1.second)).maximum(:created_at)
          last ? last + 0.002.seconds : at
        end

        def write!(comment, conversation, at, attributes)
          message = build(conversation, comment.own? ? :outgoing : :incoming, content(comment), at, **attributes)
          if comment.own?
            message.status = :delivered
            # Chatwoot's mark of a reply made outside the helpdesk by a person.
            message.content_attributes = message.content_attributes.merge('external_echo' => true)
            # The text is what people see under the post: Chatwoot's Liquid
            # placeholders in an outgoing message are not filled in.
            message.define_singleton_method(:liquid_content_processed?) { true }
          else
            message.sender = conversation.contact
          end
          message.save!
          message
        end

        def build(conversation, type, content, at, **attributes)
          conversation.messages.new(account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: type, content: content,
                                    created_at: at, updated_at: at, **attributes)
        end

        def line(key, locale, **)
          I18n.t("inclamo.comments.receiving.#{key}", locale: locale, **)
        end
        private_class_method :answers, :time_in, :write!, :build, :line
      end
    end
  end
end
