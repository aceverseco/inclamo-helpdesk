# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # The agent in the comments as the dashboard's calls answer it
      # (custom/swagger/inclamo.yml: CommentAgent, CommentDraft).
      module Overview
        module_function

        # The switch, the categories with their counters, the turns taken and why
        # the agent stands still, of the whole store.
        def settings(account)
          agent = Inclamo::CommentAgent.for(account.id)
          connection = Inclamo::AiConnection.active_for(account.id)
          {
            enabled: Agent.on?(account.id), available: connection&.agent_bot_id.present?,
            changed_by: person(agent.changed_by), changed_at: agent.changed_at,
            modes: modes(account), turns: Stops::CEILINGS.map { |one| { kind: one.kind, used: Stops.used(account.id, one), limit: one.turns } },
            stops: stops(account)
          }
        end

        def modes(account)
          counts = Earned.counts(account.id)
          Inclamo::CommentMode.all_for(account.id).map do |mode|
            count = counts.fetch(mode.category, Earned::NONE)
            {
              category: mode.category, mode: mode.mode, automatic_replies: mode.automatic_replies,
              drafts: { decided: count.drafts, unedited: count.unedited, needed: Earned::DRAFTS },
              automatic_replies_offered: !mode.automatic_replies && count.earned?,
              changed_by: person(mode.changed_by), changed_at: mode.changed_at
            }
          end
        end

        def stops(account, scope: Inclamo::CommentAgentStop.where(account_id: account.id))
          scope.active.preload(:comment_account, :post).order(id: :desc).map { |one| stop(one) }
        end

        def stop(record)
          {
            id: record.id, kind: record.kind, started_at: record.started_at, ends_at: record.ends_at, comments: record.comments_count,
            comment_account: record.comment_account && { id: record.comment_account_id, platform: record.comment_account.platform, name: record.comment_account.name },
            post: record.post && { id: record.post_id, caption: record.post.caption }, liftable: record.liftable?, lifted_at: record.lifted_at
          }
        end

        # A draft, or any other proposal, with why it cannot be sent now.
        def proposal(record)
          comment = record.comment
          refusal = Drafts.refusal(record) if record.draft?
          room = Room.of(record) if record.draft?
          {
            id: record.id, state: record.state, action: record.action, category: record.category, language: record.language,
            comment_id: record.comment_id, message_id: comment.message_id, conversation_id: comment.thread&.conversation&.display_id, platform: comment.platform,
            post: { id: comment.post_id, caption: comment.post.caption }, author_name: comment.author_name,
            comment: { text: comment.text, attachment_type: comment.attachment_type, written_at: comment.written_at },
            text: record.proposed_text, sent_text: record.sent_text, edited: record.edited, introduction: record.introduction,
            marker: (Marker.for(record.language) if record.reply?), text_limit: room&.fetch(:limit), text_unit: room&.fetch(:unit),
            product: record.product_id && { id: record.product_id, variant_id: record.variant_id, title: record.product_title },
            reason: record.reason, refusal: refusal && { code: refusal, message: I18n.t("inclamo.comments.errors.#{refusal}") },
            decided_by: person(record.decided_by), decided_at: record.decided_at, created_at: record.created_at
          }
        end

        # One conversation: the agent's turn at its newest comment, whether it wrote
        # a note since, as it does when it hands the comment over, and what it
        # proposed there, the newest first.
        def conversation(thread)
          turn = Inclamo::CommentTurn.of_thread(thread).order(id: :desc).first
          proposals = Inclamo::CommentProposal.of_thread(thread).preload(:decided_by, comment: [:post, { thread: :conversation }]).order(id: :desc).limit(50)
          {
            turn: turn && { comment_id: turn.comment_id, state: turn.state, result: turn.result, begun_at: turn.begun_at, finished_at: turn.finished_at,
                            noted: Notes.since?(thread.conversation, turn.begun_at) },
            proposals: proposals.map { |one| proposal(one) }, suggested_product: suggested(thread.post)
          }
        end

        def suggested(post)
          return if post.product_confirmed? || post.suggested_product_id.nil?

          { id: post.suggested_product_id, variant_id: post.suggested_variant_id, title: post.suggested_product_title, suggested_at: post.suggested_product_at }
        end

        def person(user)
          user&.slice(:id, :name)
        end
        private_class_method :modes, :person
      end
    end
  end
end
