# frozen_string_literal: true

module Inclamo
  module Meta
    # The questions to the connected AI service about shoppers' comments
    # (capability meta-comment-agent; docs/ai-connector.md §1.7). Its bot for
    # private messages hears nothing of them: a comment goes to a call of its
    # own, and to nobody when the service does not have that call.
    module CommentTurns
      # What a shopper writes in one go is one question.
      GATHER = 15.seconds
      # A later answer is refused: the shopper has a person's by then, or none.
      ANSWERED_WITHIN = 10.minutes
      # Comments of one question, the latest ones.
      AT_ONCE = 20
      # A service without the call is asked again after this.
      UNSUPPORTED_FOR = 1.hour
      # What overtook a turn without answering the shopper: the AI is asked anew.
      ANEW = %w[new_question questions_changed binding_changed product_changed thread_merged comment_deleted comment_hidden comments_off
                ai_disconnected].freeze

      module_function

      # Why the AI cannot be asked about comments of the account, or nil.
      def unavailable(account_id)
        connection = Comments.ai_connection(account_id)
        return 'not_connected' unless connection&.agent_bot_id

        'not_supported' if ::Redis::Alfred.get(unsupported_key(connection))
      end

      # The questions of a shopper that wait for the store, the oldest first.
      def questions(thread)
        thread.comments.waiting.order(:written_at, :id).last(AT_ONCE)
      end

      # Called when a thread has a question the AI has not seen, or has it
      # again. What was prepared without that question is not sent any more.
      def later(thread)
        return if Comments.ai_connection(thread.account_id).nil?

        thread.with_lock do
          next unless thread.ai?

          ApplicationRecord.uncached { thread.turns.unsent.each { |turn| turn.finish('stale', 'new_question') } }
          CommentQuestionJob.set(wait: GATHER).perform_later(thread.id)
        end
      end

      # The same, once nobody has written for a moment. A draft that a person
      # asked for stays one.
      def ask_now(thread)
        unsupported = unavailable(thread.account_id) == 'not_supported'
        return ThreadOwnership.hand_over(thread, reason: 'not_supported') if unsupported && questions(thread).any?

        last = thread.turns.order(:id).last
        by_person = last&.asked_by == 'person' && ANEW.include?(last.problem)
        ask(thread, asked_by: by_person ? 'person' : 'comment', user: (last.user if by_person))
      end

      # The new turn, or why there is none: :ai_unavailable, :no_question or
      # :turn_open.
      def ask(thread, asked_by:, user: nil)
        return :ai_unavailable if unavailable(thread.account_id) || !thread.source.wanted?

        joined = thread.with_lock { join(thread, user) } if asked_by == 'person'
        return joined if joined

        limits = CommentLimits.current
        turn = CommentLimits.alone(thread.account_id) do
          next :ai_unavailable if limits&.asking_waits_until(thread.account_id)&.future?

          thread.with_lock { new_turn(thread, asked_by, user) }
        end
        CommentTurnJob.perform_later(turn.id) if turn.is_a?(MetaCommentTurn)
        turn
      end

      # Hands the question to the AI service, which answers later
      # (CommentDecision). Raises Ai::Error::NotAnswered when it says nothing.
      def put(turn)
        facts = PostFacts.of(turn.thread.post)
        connection = Comments.ai_connection(turn.thread.account_id)
        token = connection&.agent_bot&.access_token&.token
        return unless still_asked?(turn)
        return give_up(turn, 'ai_disconnected') unless token

        Ai::ServiceClient.new.comment_turn(service_url: connection.service_url, connection_id: connection.connection_id,
                                           token: token, turn: TurnPayload.new(turn, facts).to_h)
      rescue Ai::Error::CommentsUnsupported
        ::Redis::Alfred.setex(unsupported_key(connection), '1', UNSUPPORTED_FOR)
        give_up(turn, 'not_supported')
      rescue Ai::Error::Refused
        give_up(turn, 'ai_refused')
      end

      # The team has the question now, with the reason. Not when the AI service
      # has answered it meanwhile: what it decided goes on.
      def give_up(turn, reason, state: 'failed', urgent: false)
        turn.thread.with_lock do
          next unless ApplicationRecord.uncached { turn.reload.state } == 'asked'

          turn.finish(state, reason)
          ThreadOwnership.hand_over(turn.thread, reason: reason, urgent: urgent)
        end
      end

      # Those the AI service took, or never got, and did not answer in time.
      def give_up_on_silence
        MetaCommentTurn.where(state: 'asked', created_at: ...ANSWERED_WITHIN.ago).includes(:thread).each { |turn| give_up(turn, 'not_answered') }
      end

      # Those of accounts whose comments the AI may not answer any more: the
      # operator tells nobody when the list changes. The thread stays as it was.
      def end_without_ai
        threads = MetaCommentThread.where.not(account_id: Comments.ai_connections.select(:account_id))
        MetaCommentTurn.where(thread_id: threads.select(:id)).end_overtaken
      end

      # Whether the turn is about what is still so. The caller holds the thread;
      # a turn that was overtaken has ended when this says no.
      def current?(turn)
        return false if turn.end_if_overtaken
        return true if ApplicationRecord.uncached { questions(turn.thread).map(&:id) } == turn.covers

        turn.finish('stale', 'questions_changed')
        false
      end

      # Whether it was asked only because somebody has saved another product or
      # link for the post, and the shopper has written nothing since.
      def rebound?(turn)
        last = turn.thread.comments.where(id: turn.covers).maximum(:created_at)
        turn.thread.turns.exists?(problem: 'binding_changed', updated_at: last..)
      end

      # Whoever asks for a draft while the AI is at the question already gets what
      # comes of it: the AI is not asked twice, and nothing goes out by itself.
      def join(thread, user)
        turn = ApplicationRecord.uncached { thread.open_turn }
        return unless turn&.state == 'asked'

        turn.update!(asked_by: 'person', user: user) if turn.asked_by == 'comment'
        turn
      end

      def new_turn(thread, asked_by, user)
        return :turn_open if thread.open_turn
        return :ai_unavailable unless thread.ai?

        questions = questions(thread)
        return :no_question if questions.empty?
        # Meta did not say whether the last reply is out: whoever looks at it first.
        return :turn_open if asked_by == 'comment' && in_doubt?(thread)

        thread.turns.create!(comment: questions.last, covers: questions.map(&:id), asked_by: asked_by, user: user,
                             thread_revision: thread.owner_revision, binding_revision: thread.post.chosen_revision)
      end

      # A reply of the AI's, or of a person under whichever of the comments.
      def in_doubt?(thread)
        thread.turns.exists?(state: 'unknown', thread_revision: thread.owner_revision) || thread.doubt_open?
      end

      def still_asked?(turn)
        turn.thread.with_lock { turn.reload.state == 'asked' && current?(turn) }
      end

      # Another service at the same address of the account is asked anew.
      def unsupported_key(connection)
        "inclamo:meta:comment-turns:unsupported:#{connection.id}:#{Digest::SHA256.hexdigest(connection.connection_id.to_s).first(16)}"
      end
      private_class_method :join, :new_turn, :in_doubt?, :still_asked?, :unsupported_key
    end
  end
end
