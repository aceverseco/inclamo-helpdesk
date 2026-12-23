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

        # Raises NotAllowed when the agent cannot have the comments. A switch this
        # call turned on is then off again; one that was on stays on.
        def turn_on!
          connection = Inclamo::AiConnection.active_for(@account.id)
          raise NotAllowed.new(:agent_not_connected, http_status: :conflict) unless connection&.agent_bot_id

          turned = turned_on?(connection.agent_bot_id)
          begin
            Inboxes.call(account: @account, user: @user)
          rescue Inclamo::Ai::Error => e
            back_to_team! if turned
            raise not_allowed(e)
          end
        end

        # The comments are the team's from this moment. An AI service that does not
        # take the inboxes back now is asked again (SyncInboxesJob).
        def turn_off!
          back_to_team!
          Inboxes.call(account: @account, user: @user)
        rescue Inclamo::Ai::Error => e
          SyncInboxesJob.set(wait: SyncInboxesJob::AGAIN_IN).perform_later(@account.id) unless e.is_a?(Inclamo::Ai::Error::NotConnected)
        end

        private

        # Whether this call turned it on: of two at once the second finds it on.
        def turned_on?(bot_id)
          agent = Inclamo::CommentAgent.for(@account.id).tap(&:save!)
          agent.with_lock do
            next false if agent.enabled && agent.agent_bot_id == bot_id

            agent.update!(enabled: true, agent_bot_id: bot_id, changed_by: @user, changed_at: Time.current)
          end
        end

        def back_to_team!
          write!(enabled: false, agent_bot_id: nil)
          Turns.hand_over_all!(@account.id)
        end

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
