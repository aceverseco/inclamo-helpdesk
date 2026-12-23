# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # The private notes the agent writes when it hands a comment over
      # (capability social-comments). One may quote the comment, so when its author
      # deletes the comment, those written since it came lose their words, as the
      # comment's own message does; the same when somebody deleted that message in
      # the helpdesk. A note of a person is the team's.
      module Notes
        module_function

        def forget!(comment)
          conversation = comment.thread&.conversation
          return unless conversation

          of(conversation, comment.created_at).find_each { |note| note.update!(content: line(comment), content_attributes: { 'deleted' => true }) }
        end

        def since?(conversation, moment)
          conversation.present? && of(conversation, moment).exists?
        end

        def of(conversation, moment)
          conversation.messages.where(private: true, sender_type: 'AgentBot', created_at: moment..)
        end

        def line(comment)
          I18n.t('inclamo.comments.receiving.deleted', locale: Mapping.locale(comment.account))
        end
        private_class_method :of, :line
      end
    end
  end
end
