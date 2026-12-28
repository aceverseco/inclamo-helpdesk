# frozen_string_literal: true

module Inclamo
  module Meta
    # The one way comments come into the helpdesk, whether a refresh or a notice
    # of Meta's brought them, in any order and any number of times. It writes
    # down who said what to whom, and calls nobody: Meta is read before
    # (CommentReader). One setup is written by one at a time.
    class CommentIntake
      # What is known of a comment only grows: of two of these the later stays.
      PLACES = %w[unplaced aside question].freeze
      UNNAMED = 'comment:'
      # Seconds that Meta's clock may be behind this one.
      CLOCKS = 5

      # `as_of`: when the reading began. What the helpdesk itself has changed
      # since is newer than what was read.
      def initialize(setup, as_of: Time.current)
        @setup = setup
        @as_of = as_of
      end

      # Takes the RemoteComments of one publication: a Publication, or the
      # MetaCommentPost that is stored already. What was written before the
      # setup began is only looked at, to see who answers whom.
      def take(publication, remote_comments)
        wanted = remote_comments.select { |one| one.written_at >= @setup.activated_at }.sort_by { |one| [one.written_at, one.external_id] }
        return if wanted.empty?

        @setup.with_lock do
          @post = post(publication)
          @asked = []
          look_at(remote_comments, publication)
          wanted.each { |one| own?(one) ? take_own(one) : take_shoppers(one) }
          place_the_unplaced
          tell_the_turns
        end
      end

      # The same for one publication of many: what cannot be written is logged,
      # answered with false, and keeps none of the others out.
      def keep(publication, remote_comments)
        take(publication, remote_comments)
        true
      rescue ActiveRecord::RecordNotFound
        raise # The setup went meanwhile, with its inbox.
      rescue StandardError => e
        id = publication.is_a?(MetaCommentPost) ? publication.publication_id : publication.id
        Rails.logger.error("Inclamo: comments under #{id} could not be kept. #{e.class}")
        false
      end

      # A comment deleted at Meta: nothing of it is kept but that it was there.
      # Of one that is not known yet a mark stays, so that a late notice of it
      # brings nothing back.
      def remove(external_id, at:)
        @setup.with_lock do
          comment = @setup.comments.find_by(external_id: external_id)
          next if comment.nil? && at < @setup.activated_at

          comment ||= @setup.comments.new(external_id: external_id, kind: 'unplaced')
          # On Instagram the replies go with it.
          replies = @setup.network == 'instagram' ? @setup.comments.where(parent_external_id: external_id) : []
          deleted = [comment, *replies].each { |one| one.update!(state: 'deleted', text: nil, attachment_type: nil, permalink: nil) }
          threads = deleted.filter_map(&:thread_id)
          MetaCommentThread.forget_names(threads)
          date_anew(threads)
          MetaCommentTurn.where(thread_id: threads).end_overtaken
        end
      end

      private

      # What the AI was about to say to a comment that has its answer by now, or
      # is hidden, is not sent any more, and it hears of what is new to it.
      def tell_the_turns
        MetaCommentTurn.where(thread_id: @known.values.map(&:thread_id)).end_overtaken
        @setup.threads.where(id: @setup.comments.waiting.where(id: @asked).select(:thread_id)).each { |thread| CommentTurns.later(thread) }
      end

      # A thread stands in the list by the last comment that is still there.
      def date_anew(thread_ids)
        last = @setup.comments.where(thread_id: thread_ids).where.not(state: 'deleted').group(:thread_id).maximum(:written_at)
        last.each { |id, time| @setup.threads.find(id).update!(last_comment_at: time) }
      end

      def own?(remote)
        remote.author_id == @setup.source_id
      end

      # What these comments may have to do with each other and with the stored.
      def look_at(remote_comments, publication)
        @read = remote_comments.index_by(&:external_id)
        @known = @setup.comments.includes(:thread).where(external_id: @read.keys | remote_comments.filter_map(&:parent_id)).index_by(&:external_id)
        own = remote_comments.select { |one| own?(one) }
        @store_names = [@setup.source_id, publication.try(:account_name), *own.map(&:author_name)].compact.map(&:downcase)
        @replies = replies(own)
      end

      # What Meta shows of a publication, as it was shown last. Facebook takes
      # longer texts than a column here holds.
      def post(publication)
        return publication if publication.is_a?(MetaCommentPost)

        keep_username(publication)
        @setup.posts.find_or_initialize_by(publication_id: publication.id).tap do |post|
          post.update!(kind: publication.type, caption: publication.caption&.first(ApplicationRecord::MAX_TEXT_COLUMN_LENGTH),
                       permalink: publication.permalink, preview_url: publication.preview_url, published_at: publication.published_at)
        end
      end

      # A publication of Instagram's names its account; where Meta left that out it
      # goes by the name of the Page (Listing).
      def keep_username(publication)
        name = publication.account_name
        return if @setup.network != 'instagram' || name.blank? || name == @setup.username

        @setup.update!(username: name) unless name == @setup.inbox.name
      end

      def take_shoppers(remote)
        comment = @known[remote.external_id] || @setup.comments.new(external_id: remote.external_id, kind: PLACES.first)
        return if comment.deleted?

        comment.thread = thread_of(comment.thread, remote)
        describe(comment, remote)
        place(comment, remote)
        keep_question(comment)
        @known[comment.external_id] = comment
      end

      # Notes what the AI has not seen of it.
      def keep_question(comment)
        comment.save!
        @asked << comment.id if comment.saved_changes.keys.intersect?(%w[kind text state thread_id])
      end

      # The store's own words are kept where they answer a shopper, from
      # wherever the store wrote them; under its own posts they are nobody's.
      def take_own(remote)
        reply = reply_behind(remote)
        if (comment = @known[remote.external_id])
          describe(comment, remote)
          comment.save!
        elsif (thread = answered_thread(remote, reply))
          comment = @setup.comments.new(external_id: remote.external_id, kind: 'store', thread: thread)
          describe(comment, remote)
          comment.save!
          @known[comment.external_id] = comment
          answered(thread, remote.written_at, reply)
        end
      end

      # The records in hand may be older than what this reading has written. A
      # reply sent from here answers what was here when it was sent: nobody could
      # have read the rest.
      def answered(thread, time, reply)
        asked = thread.comments.where(kind: 'question', answered_at: nil, written_at: ..time)
        asked = asked.where(created_at: ..reply.created_at).or(asked.where(id: reply.comment_id)) if reply
        # rubocop:disable Rails/SkipsModelValidations
        MetaCommentThread.where(id: thread.id, last_comment_at: ...time).update_all(last_comment_at: time, updated_at: Time.current)
        asked.update_all(answered_at: time, updated_at: Time.current)
        # rubocop:enable Rails/SkipsModelValidations
      end

      def describe(comment, remote)
        return if comment.deleted? || (comment.persisted? && comment.updated_at > @as_of)

        comment.assign_attributes(
          parent_external_id: remote.parent_id, text: remote.text, tagged: remote.tagged, attachment_type: remote.attachment_type,
          permalink: remote.permalink, written_at: remote.written_at,
          state: { true => 'hidden', false => 'visible' }.fetch(remote.hidden, comment.state)
        )
      end

      # The author's thread under this publication. A comment whose author Meta
      # names only now goes to the author, with what the store answered it.
      def thread_of(current, remote)
        if current && [nil, current.author_key].include?(remote.author_id)
          current.update!(author_name: remote.author_name || current.author_name)
          return current
        end

        thread = @setup.threads.find_or_initialize_by(post: @post, author_key: remote.author_key)
        thread.update!(account_id: @setup.account_id, author_name: remote.author_name || thread.author_name,
                       last_comment_at: [thread.last_comment_at, current&.last_comment_at, remote.written_at].compact.max)
        hand_over(current, thread) if current
        thread
      end

      def hand_over(current, thread)
        ThreadOwnership.merge(current, thread)
        current.comments.update_all(thread_id: thread.id) # rubocop:disable Rails/SkipsModelValidations
        @known.each_value { |one| one.thread = thread if one.thread_id == current.id }
        current.delete
      end

      # Whom the store answers: whoever the helpdesk replied to, else the person
      # it names, else the one under whose comment it stands. The comment that
      # was replied to may have found its author in this very reading.
      def answered_thread(remote, reply)
        return unless remote.parent_id

        (reply.comment.reload.thread if reply) || named_thread(remote) || @known[remote.parent_id]&.thread
      end

      # The helpdesk's replies that may be these: those Meta gave an id for, and
      # those whose sending nobody has heard the end of.
      def replies(own)
        return [] if own.empty?

        actions = MetaCommentAction.where(kind: 'reply', comment_id: @setup.comments.select(:id)).includes(comment: :thread)
        actions.where(external_id: own.map(&:external_id)).or(actions.where(external_id: nil, state: %w[sending unknown])).order(:id).to_a
      end

      # The helpdesk's reply that this is. One that Meta never answered about is
      # known by its text, and with that it is known that it was sent.
      def reply_behind(remote)
        given = @replies.find { |reply| reply.external_id == remote.external_id }
        return given if given

        reply = @replies.find { |one| one.external_id.nil? && same?(one, remote) }
        settle(reply, remote) if reply && CommentActions.unknown?(reply)
        reply
      end

      def settle(reply, remote)
        reply.update!(state: 'done', problem: nil, external_id: remote.external_id)
        MetaCommentTurn.find_by(action: reply)&.settle
      end

      def same?(reply, remote)
        [reply.comment.external_id, reply.comment.parent_external_id].compact.include?(remote.parent_id) &&
          reply.text.to_s.squish == remote.text.to_s.squish && remote.written_at > reply.created_at - CLOCKS
      end

      # Several threads may go by one name while Meta gives no ids: whoever
      # speaks under the same comment is meant before anybody else.
      def named_thread(remote)
        return if remote.named.empty?

        threads = @setup.threads.where(post: @post).order(last_comment_at: :desc)
        threads = @setup.network == 'instagram' ? threads.where('lower(author_name) IN (?)', remote.named) : threads.where(author_key: remote.named)
        threads.find_by(id: @setup.comments.discussion(remote.parent_id).select(:thread_id)) || threads.first
      end

      # Decides whom a comment speaks to, as far as that is not known yet.
      def place(comment, remote)
        return if comment.kind == PLACES.last

        kind = place_of(remote)
        return unless PLACES.index(kind) > PLACES.index(comment.kind)

        comment.kind = kind
        # It may be read later than the store's answer to it.
        comment.answered_at = answer_after(remote.written_at, comment.thread) if kind == PLACES.last
      end

      # By the store in Meta's own applications: a reply sent from here was
      # written without this comment.
      def answer_after(time, thread)
        sent_here = MetaCommentAction.where(kind: 'reply', comment_id: @setup.comments.select(:id)).where.not(external_id: nil).select(:external_id)
        thread.comments.where(kind: 'store', written_at: time..).where.not(state: 'deleted').where.not(external_id: sent_here).minimum(:written_at)
      end

      def place_of(remote)
        parent = remote.parent_author_id || author_of(remote.parent_id)
        return 'question' if said_to_store?(remote, parent)
        return 'aside' if remote.named.any?
        return 'unplaced' if parent.nil?

        same_person?(remote, parent) && store_spoke_before?(remote) ? 'question' : 'aside'
      end

      def said_to_store?(remote, parent)
        remote.parent_id.nil? || parent == @setup.source_id || remote.named.intersect?(@store_names)
      end

      # Whether somebody writes under their own comment. While Meta names only
      # one of the two, or neither, it may well be so.
      def same_person?(remote, parent)
        remote.author_id.nil? || parent.start_with?(UNNAMED) || parent == remote.author_id
      end

      # As RemoteComment#author_key; nil for a comment nobody has read.
      def author_of(external_id)
        read = @read[external_id]
        return read.author_id if read&.author_id

        known = @known[external_id]
        return @setup.source_id if known&.store?

        known&.thread&.author_key || read&.author_key
      end

      # Whether the store has answered under the same comment by then.
      def store_spoke_before?(remote)
        return true if @read.values.any? { |one| own?(one) && one.parent_id == remote.parent_id && one.written_at <= remote.written_at }

        @setup.comments.exists?(kind: 'store', parent_external_id: remote.parent_id, written_at: ..remote.written_at)
      end

      # Replies that came before the comment they answer.
      def place_the_unplaced
        replies = @setup.comments.includes(:thread).where(kind: 'unplaced', parent_external_id: @read.keys).where.not(state: 'deleted')
        replies.each do |comment|
          author = comment.thread.author_key
          place(comment, RemoteComment.new(external_id: comment.external_id, parent_id: comment.parent_external_id,
                                           author_id: (author unless author.start_with?(UNNAMED)), written_at: comment.written_at))
          keep_question(comment)
        end
      end
    end
  end
end
