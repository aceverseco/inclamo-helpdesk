# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # The store's "AI answers comments" (capability social-comments), off until
      # an administrator turns it on. On, the agent gets the comments inboxes;
      # off, no comment waits for it, whether or not the AI service could be told.
      class Switch
        # What the AI service or the connection said, in the section's words.
        CODES = {
          'not_connected' => :agent_not_connected, 'busy' => :agent_busy, 'inbox_has_bot' => :agent_inbox_has_bot, 'refused' => :agent_refused,
          'change_unsupported' => :agent_refused
        }.freeze

        def initialize(account, user)
          @account = account
          @user = user
        end

        # Raises NotAllowed when the agent cannot have the comments; the switch
        # then stays off.
        def turn_on!
          connection = Inclamo::AiConnection.active_for(@account.id)
          raise NotAllowed.new(:agent_not_connected, http_status: :conflict) unless connection&.agent_bot_id

          write!(enabled: true, agent_bot_id: connection.agent_bot_id)
          begin
            Inboxes.call(account: @account, user: @user)
          rescue Inclamo::Ai::Error => e
            write!(enabled: false, agent_bot_id: nil)
            raise not_allowed(e)
          end
        end

        # The comments are the team's from this moment. An AI service that does not
        # take the inboxes back now is asked again (SyncInboxesJob).
        def turn_off!
          write!(enabled: false, agent_bot_id: nil)
          Turns.hand_over_all!(@account.id)
          Inboxes.call(account: @account, user: @user)
        rescue Inclamo::Ai::Error => e
          SyncInboxesJob.set(wait: SyncInboxesJob::AGAIN_IN).perform_later(@account.id) unless e.is_a?(Inclamo::Ai::Error::NotConnected)
        end

        private

        def write!(**attributes)
          Inclamo::CommentAgent.for(@account.id).update!(changed_by: @user, changed_at: Time.current, **attributes)
        end

        def not_allowed(error)
          code = CODES.fetch(error.code, :agent_not_answered)
          status = code == :agent_not_answered ? :bad_gateway : :conflict
          NotAllowed.new(code, reason: (error.message if error.is_a?(Inclamo::Ai::Error::Refused)), http_status: status)
        end
      end
    end
  end
end
