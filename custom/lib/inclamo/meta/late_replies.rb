# frozen_string_literal: true

module Inclamo
  module Meta
    # Puts ReplyWindow to use wherever Chatwoot creates, sends or announces a
    # message of a Page's inbox, in place of its installation-wide switch
    # (ENABLE_MESSENGER_CHANNEL_HUMAN_AGENT), which would send the tag of a late
    # reply with whatever carries an employee's name: a macro, a program with
    # their token. Prepended in custom/config/overlay.rb.
    module LateReplies
      # In a message's additional_attributes, which no request can write:
      # a signed-in employee typed this message in the dashboard.
      MARK = 'inclamo_typed_in_dashboard'
      REQUEST = :inclamo_typed_reply

      class Refused < StandardError; end

      def self.typed?(message)
        message.additional_attributes.to_h[MARK] == true
      end

      # Runs the block while `params` are the dashboard's request to send a reply.
      def self.typing(params)
        before = Thread.current[REQUEST]
        Thread.current[REQUEST] = params
        yield
      ensure
        Thread.current[REQUEST] = before
      end

      # Only this request's own parameters: whatever else is created while it
      # runs (a rule, a bot) was not typed.
      def self.typing?(params)
        params.equal?(Thread.current[REQUEST])
      end

      # Api::V1::Accounts::Conversations::MessagesController. An access token
      # belongs to a program, also when it is an employee's.
      module Request
        def create
          return super if authenticate_by_access_token? || !Current.user.is_a?(User)

          LateReplies.typing(params) { super }
        end
      end

      # Api::V1::Accounts::ConversationsController: a conversation that starts
      # with a message is not made when the message is refused.
      module NewConversation
        def create
          super
        rescue Refused => e
          render_could_not_create_error(e.message)
        end
      end

      # Messages::MessageBuilder. A request is refused here and nothing is
      # stored. A macro, a rule or a bot has nobody to tell: its message is
      # stored and fails with the reason when it is about to be sent.
      module Building
        private

        def message_params
          super.tap do |attributes|
            next if attributes[:private]

            typed = inclamo_typed?(attributes)
            inclamo_check_window(attributes, typed) if @params.instance_of?(ActionController::Parameters)
            attributes[:additional_attributes] = attributes[:additional_attributes].to_h.merge(MARK => true) if typed
          end
        end

        def inclamo_typed?(attributes)
          LateReplies.typing?(@params) && @conversation.inbox.channel_type == 'Channel::FacebookPage' &&
            attributes[:message_type] == 'outgoing' && attributes[:sender].is_a?(User) &&
            @automation_rule.blank? && @params[:campaign_id].blank?
        end

        # What is not sent to the shopper is let through, as
        # Base::SendOnChannelService has it.
        def inclamo_check_window(attributes, typed)
          return if attributes[:message_type] == 'activity' || attributes[:source_id].present?

          refusal = ReplyWindow.for(@conversation)&.refusal(typed: typed)
          raise Refused, refusal if refusal
        end
      end

      # Facebook::SendOnFacebookService and Instagram::Messenger::SendOnInstagramService:
      # time may have run out, or the approval gone, since the message was created.
      module Sending
        private

        def perform_reply
          refusal = inclamo_window.refusal(typed: LateReplies.typed?(message))
          return super unless refusal

          Messages::StatusUpdateService.new(message, 'failed', refusal).perform
        end

        def merge_human_agent_tag(params)
          return super unless inclamo_window.late?

          params.merge(messaging_type: 'MESSAGE_TAG', tag: 'HUMAN_AGENT')
        end

        # Chatwoot's own answer, from its switch and the sender alone.
        def human_agent_tag_applicable?
          false
        end

        # One decision for a message, however many parts it is sent in.
        def inclamo_window
          @inclamo_window ||= ReplyWindow.for(conversation)
        end
      end

      # Conversation: the composer stays open for a late reply.
      module Composer
        def can_reply?
          window = ReplyWindow.for(self)
          window ? !window.closed? : super
        end
      end

      # Conversations::MessageWindowService: whoever asks it sends by itself.
      module Automatic
        def can_reply?
          window = ReplyWindow.for(@conversation)
          window ? window.open? : super
        end
      end

      # CsatSurveyService and MessageTemplates::Template::AutoResolve ask the
      # conversation, which counts a late reply in.
      module AutomaticMessage
        private

        def within_messaging_window?
          window = ReplyWindow.for(conversation)
          window ? window.open? : super
        end
      end
    end
  end
end
