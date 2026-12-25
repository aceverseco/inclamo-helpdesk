# frozen_string_literal: true

module Inclamo
  module Meta
    # Answers, hides, shows or deletes one comment at Meta, for a person
    # (capability meta-comment-actions), or answers it for the AI (capability
    # meta-comment-dispatch). The action is written down before Meta
    # is called, so that the same one asked for twice is carried out once, and
    # one that Meta never answered is known to be open. Nothing here goes
    # through Chatwoot's messages: no variable is filled in, no greeting or
    # survey follows, and a refusal is never made up for in another channel.
    class CommentActions
      # Why the comment was not touched, or for :outcome_unknown, that nobody
      # knows whether it was.
      class Refused < StandardError
        attr_reader :code

        def initialize(code)
          super(code.to_s)
          @code = code
        end
      end

      # Where a reply lands: under which comment, and what it has to begin with
      # there for its reader to know that it is meant for them.
      Place = Struct.new(:external_id, :prefix, keyword_init: true)

      REPLIES = { 'facebook' => 'comments', 'instagram' => 'replies' }.freeze
      HIDDEN = { 'facebook' => 'is_hidden', 'instagram' => 'hide' }.freeze
      REFUSALS = { Error::RECONNECT => :reconnect, Error::PERMISSION => :permission_missing, Error::RATE_LIMITED => :rate_limited }.freeze
      # Seconds to learn what the access allows, and to look for an earlier
      # reply: Meta takes up to four to write.
      LOOK_LIMIT = 4
      # No request lasts longer: an action still being sent then was cut off.
      AT_WORK_FOR = 1.minute

      # Instagram takes replies under first-level comments only: one to a reply
      # stands beside it and names whom it answers, as in Instagram's own app.
      def self.place(comment)
        return Place.new(external_id: comment.external_id) if comment.thread.source.network != 'instagram' || comment.parent_external_id.nil?

        name = comment.thread.author_name
        Place.new(external_id: comment.parent_external_id, prefix: ("@#{name} " if name.present?))
      end

      # Whether nobody will ever say how the action ended by themselves.
      def self.unknown?(action)
        action.state == 'unknown' || (action.state == 'sending' && action.updated_at < AT_WORK_FOR.ago)
      end

      # `user`: nil for a reply that the AI sends by itself, which takes a `turn`.
      def initialize(comment, user:, deadline:)
        @comment = comment
        @setup = comment.source
        @user = user
        @deadline = deadline
        @client = Client.new
      end

      # `operation_id` names one press of the button, however often it arrives.
      # `again`: the person knows that an earlier reply may be out already. It is
      # looked for once more even so.
      # `seen`: the highest id of the store's comments the person saw in the
      # thread, 0 for none; nil when the caller does not say.
      # `turn`: the AI's turn the text comes from. It is told of the action in
      # the same write, so that it always knows what may be out.
      def reply(text, operation_id, again: false, seen: nil, turn: nil)
        act('reply', operation_id, text: publishable(text), again: again, seen: seen, turn: turn)
      end

      # The text as it would be published under the comment. Refused when it may
      # not be, before Meta is asked anything.
      def publishable(text)
        # No database takes this character, and nobody sees it.
        text = text.to_s.delete("\u0000").strip
        prefix = prefix_for(text)
        problem = PublicText.problem(text, limit: PublicText::LIMITS.fetch(@setup.network) - prefix.length)
        refuse!(:"text_#{problem}") if problem

        "#{prefix}#{text}"
      end

      def hide
        act('hide')
      end

      def show
        act('show')
      end

      def delete
        act('delete')
      end

      private

      def act(kind, operation_id = SecureRandom.uuid, text: nil, **known)
        return if done_before?(operation_id)

        refuse!(:comment_deleted) if @comment.deleted?
        source = allowed_source(known[:turn])
        look_for_first if known[:again]
        action = take(kind, operation_id, text, **known)
        carry_out(action, source) if action
      end

      # What the same operation came to the first time. One that Meta refused
      # sent nothing and may be tried again.
      def done_before?(operation_id)
        action = @comment.actions.find_by(operation_id: operation_id)
        return false if action.nil? || action.state == 'refused'
        return true if action.state == 'done'

        refuse!(self.class.unknown?(action) ? :outcome_unknown : :already_sending)
      end

      # The source with the access it has now, as Meta says it at this moment.
      # Whoever lost the inbox while Meta was asked does nothing any more.
      def allowed_source(turn)
        channel = @setup.inbox.channel
        grants = GrantsReader.read([channel], fresh: true, deadline: brief).fetch(channel.id)
        source = sources(turn).find { |one| one.id == @setup.source && one.inbox.id == @setup.inbox_id }
        refuse!(:not_found) unless source

        refuse_unless_answerable(CommentAccess.of(source, grants))
        source
      rescue Error
        refuse!(:meta_unavailable)
      end

      # Nobody has to be a member of the inbox for the AI to answer in it.
      def sources(turn)
        return Source.visible_now_to(@user) if @user

        turn ? ApplicationRecord.uncached { Inbox.where(id: @setup.inbox_id).flat_map { |inbox| Source.of(inbox) } } : []
      end

      def refuse_unless_answerable(access)
        refuse!(:meta_unavailable) if access.answer.nil?
        refuse!(access.status == Error::RECONNECT ? :reconnect : :permission_missing) unless access.answer
      end

      def brief
        Deadline.new([LOOK_LIMIT, @deadline.left].min)
      end

      # Before a reply goes out once more, Meta has to show the place of the
      # first one without it: whoever asks may have looked too early or not at
      # all. One that is there is settled by that, and seen before the next.
      def look_for_first
        return unless reply_open?

        refuse!(:outcome_unknown) unless CommentRefresh.look_for_reply(@comment, deadline: brief)
        refuse!(:answered_meanwhile) unless reply_open?
      rescue Error
        refuse!(:outcome_unknown)
      end

      # Writes the action down, unless something stands in its way.
      def take(kind, operation_id, text, turn: nil, **known)
        @comment.with_lock do
          # A request remembers what it has read, and others were at work since.
          ApplicationRecord.uncached do
            next if done_before?(operation_id)

            refuse_while_open(kind)
            refuse_reply(turn: turn, **known) if kind == 'reply'
            refuse!(:taken_over) if turn && !MetaCommentThread.exists?(id: turn.thread_id, owner: 'ai', owner_revision: turn.thread_revision)
            @comment.actions.find_or_initialize_by(operation_id: operation_id)
                    .tap { |action| action.update!(kind: kind, text: text, user: @user, state: 'sending', problem: nil) }
                    .tap { |action| turn&.update!(action: action) }
          end
        end
      rescue ActiveRecord::RecordNotFound
        refuse!(:not_found)
      end

      # One at a time per comment, and one reply at a time per thread: two people,
      # or a person and the AI, would answer the same questions twice.
      def refuse_while_open(kind)
        refuse!(:comment_deleted) if @comment.deleted?
        started = @comment.actions.where(state: 'sending')
        started = started.or(MetaCommentAction.where(kind: 'reply', state: 'sending', comment_id: @comment.thread.comment_ids)) if kind == 'reply'
        refuse!(:already_sending) if started.any? { |one| !self.class.unknown?(one) }
      end

      # No second reply while the first may be out, nor over one of the store
      # that the person has not seen: a colleague may have been quicker. A reply
      # of the AI's answers all that the shopper has asked, so it also waits for
      # the end of one under another of their comments. Meta of Instagram: "You
      # cannot reply to hidden comments."
      def refuse_reply(again:, seen:, turn:)
        hidden = @setup.comments.exists?(external_id: place.external_id, state: 'hidden')
        refuse!(:under_hidden) if hidden && @setup.network == 'instagram'
        refuse!(:outcome_unknown) if !again && (reply_open? || (turn && @comment.thread.reply_in_doubt))
        refuse!(:answered_meanwhile) if seen && MetaComment.where(thread_id: @comment.thread_id, kind: 'store').where.not(state: 'deleted')
                                                           .exists?(['id > ?', seen])
      end

      # A later reply that is out was sent by a person who knew. One that Meta
      # refused says nothing of those before it.
      def reply_open?
        @comment.actions.where(kind: 'reply').where.not(state: 'refused').order(:updated_at, :id).last&.then { |last| self.class.unknown?(last) }
      end

      def carry_out(action, source)
        answer = ask(action, token: source.token, time_limit: @deadline.left)
      rescue Error => e
        Rails.logger.warn("Inclamo: action #{action.id} (#{action.kind}) on a comment was not carried out. #{e.message}")
        not_done(action, source, e)
      else
        done(action, source, answer)
      end

      # Meta's id of the reply, or true. Any other answer is as good as none.
      def ask(action, **)
        answer = case action.kind
                 when 'reply' then @client.post("#{path(place.external_id)}/#{REPLIES.fetch(@setup.network)}", params: { message: action.text }, **)
                 when 'delete' then @client.delete(path, **)
                 else @client.post(path, params: { HIDDEN.fetch(@setup.network) => action.kind == 'hide' }, **)
                 end
        result = action.kind == 'reply' ? answer['id'].presence : answer['success'] == true
        result || raise(Error, Error::UNAVAILABLE)
      end

      def done(action, source, answer)
        action.update!(state: 'done', external_id: (answer.to_s if action.kind == 'reply'))
        case action.kind
        when 'reply' then keep_reply(action, source)
        when 'delete' then remove
        else
          @comment.with_lock { @comment.update!(state: action.kind == 'hide' ? 'hidden' : 'visible') unless @comment.deleted? }
          MetaCommentTurn.where(thread_id: @comment.thread_id).end_overtaken
        end
      end

      def not_done(action, source, error)
        # A limit is an answer: Meta did not even look at the request.
        if error.status != Error::RATE_LIMITED && error.silent?
          action.update!(state: 'unknown')
          refuse!(:outcome_unknown)
        end

        action.update!(state: 'refused', problem: error.status)
        refuse!(REFUSALS.fetch(error.status, :meta_refused)) unless error.gone?
        refuse!(:meta_refused) unless gone?(source)
        remove
        refuse!(:comment_deleted)
      end

      # Meta says the same of a deleted comment and of one that does not take
      # this action. A deleted one never comes back here, so it is looked at.
      def gone?(source)
        @client.object(path, params: { fields: 'id' }, token: source.token, time_limit: @deadline.left)
        false
      rescue Error => e
        e.gone?
      end

      # The reply goes through the intake like any other comment of the store:
      # Meta's own notice of it and the next refresh find it there. It is out
      # already, so what goes wrong here is left to them.
      def keep_reply(action, source)
        post = @comment.thread.post
        reply = RemoteComment.new(
          external_id: action.external_id, publication_id: post.publication_id, parent_id: place.external_id, author_id: source.external_id,
          author_name: source.name, text: action.text, written_at: Time.current, hidden: false, named: []
        )
        CommentIntake.new(@setup).take(post, [reply])
      rescue StandardError => e
        Rails.logger.error("Inclamo: the reply of action #{action.id} is out and was not stored. #{e.class}")
      end

      def remove
        CommentIntake.new(@setup).remove(@comment.external_id, at: Time.current)
      end

      # Nothing when the text names its reader itself.
      def prefix_for(text)
        prefix = place.prefix.to_s
        named = /(?<![[:alnum:]_.])#{Regexp.escape(prefix.strip)}(?![[:alnum:]_]|\.[[:alnum:]_])/i
        prefix.empty? || text.match?(named) ? '' : prefix
      end

      def place
        self.class.place(@comment)
      end

      def path(external_id = @comment.external_id)
        URI.encode_www_form_component(external_id)
      end

      def refuse!(code)
        raise Refused, code
      end
    end
  end
end
