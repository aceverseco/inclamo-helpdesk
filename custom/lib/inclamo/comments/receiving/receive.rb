# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # Writes a comment the helpdesk does not hold yet, from a webhook or a poll.
      # It is written under a lock of its id and the table's unique key, so a
      # repeated event, a poll beside an event and Instagram's two notices about
      # one comment under a boosted post end in one row and one message.
      #
      # - A new comment of somebody else opens the commenter's conversation under
      #   the post, or goes on in it. New means written after comments were turned
      #   on for the account, and read within a day of it
      #   (Inclamo::Comment.fresh?); any other is only counted.
      # - A comment of the connected account itself is never incoming. A reply the
      #   helpdesk published answers its action, and settles it when its answer
      #   was lost (Inclamo::CommentAction.claim_published!). Any other was
      #   written in the platform's own app: under a commenter's comment it is
      #   shown as the team's reply in that conversation.
      # - A comment under an ad is filed under the ad's original post when the
      #   platform names it.
      class Receive
        # How long a public reply of the helpdesk may be on its way: longer than
        # Client::DEFAULT_TIME_LIMIT.
        IN_FLIGHT = 60.seconds

        # comment, post: Remote's. `post` is what the caller knows of the post.
        def initialize(comment_account, comment, source:, post: nil, client: nil, now: Time.current)
          @account = comment_account
          @comment = comment
          @told = post
          @source = source
          @client = client
          @now = now
          @strategy = Receiving.for(comment_account.platform)
        end

        # What became of the comment:
        #   :received       in the commenter's conversation
        #   :counted        only counted on the post's card
        #   :known          held already
        #   :ours           a reply the helpdesk published
        #   :team_reply     the store's reply from the platform's app, shown as the team's
        #   :own            another comment of the store, not shown
        #   :removed        deleted on the platform before the helpdesk took it
        #   :elsewhere      held by another store of the installation, and stays there
        #   :in_flight      may be a reply of ours whose call has not returned: try again shortly
        #   :author_unknown the platform does not say who wrote it, so it may be ours
        #   :invalid        without a usable id
        def call
          return :invalid unless [@comment.external_id, post_id].all? { |id| id.to_s.match?(Client::ID_FORMAT) }

          known = held
          return known if known
          return :removed if removed?

          @own = @strategy.own?(@account, @comment)
          return author_unknown if fresh? && !@own && (@own.nil? || @comment.author_id.blank?)

          prepare
          result = write
          # Its message is no longer one that was not sent.
          PublishedReply.record!(@action) if @action
          log(result)
          result
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
          # The send job wrote down the same reply at this moment (PublishedReply).
          held || raise
        end

        private

        # Nothing is written, so that a later reading may still name the author.
        def author_unknown
          Receiving.log(:warn, "#{@account.platform} comment #{@comment.external_id} came without its author by #{@source}")
          :author_unknown
        end

        # The platform is asked before any lock is taken.
        def prepare
          @parent = parent if fresh?
          @details = Posts.details(@account, post_id, @told, client)
        end

        def write
          Inclamo::Comment.transaction do
            Inclamo::Comment.hold!(@account.platform, @comment.external_id)
            known = held
            next known if known
            next :removed if removed?

            post = Posts.save!(@account, post_id, @details, ad: @strategy.ad_post?(@comment, @details), active_at: @comment.written_at)
            next write_own(post) if @own

            fresh? ? open_conversation(post) : count(post)
          end
        end

        def open_conversation(post)
          thread = Mapping.find_or_create_thread!(post, author_id: @comment.author_id, author_name: @comment.author_name)
          comment = create!(post, thread: thread, **said)
          Agent::Turns.admit!(comment)
          Display.show!(comment, @parent)
          :received
        end

        # Neither its text nor its author is kept.
        def count(post)
          create!(post)
          :counted
        end

        def write_own(post)
          @action = Inclamo::CommentAction.claim_published!(
            post: post, external_id: @comment.external_id, parent_external_id: @comment.parent_external_id, text: @comment.text
          )
          if @action
            create!(post, own: true, thread: @action.comment.thread, message: @action.message, **said)
            return :ours
          end
          return :in_flight if reply_in_flight?(post)

          answered = @strategy.answered(@parent, @comment)
          return show_team_reply(post, answered) if answered&.thread&.conversation

          create!(post, own: true, **said)
          :own
        end

        def show_team_reply(post, answered)
          Display.show!(create!(post, own: true, thread: answered.thread, **said), answered)
          answered.update!(reply_external_id: @comment.external_id) if !answered.own? && answered.reply_external_id.blank?
          Agent::Turns.team_answered!(answered)
          :team_reply
        end

        def create!(post, **more)
          post.comments.create!(
            account_id: post.account_id, platform: @account.platform, external_id: @comment.external_id,
            parent_external_id: @comment.parent_external_id, written_at: @comment.written_at, first_read_at: @now,
            state: @comment.hidden ? Inclamo::Comment::HIDDEN : Inclamo::Comment::VISIBLE, liked: @comment.liked || false,
            from_ad: @comment.ad_id.present? || post.ad, ad_id: @comment.ad_id, **more
          )
        end

        # The database takes no zero byte.
        def said
          { author_id: @comment.author_id, author_name: @comment.author_name, text: @comment.text&.delete("\u0000"),
            attachment_type: @comment.attachment_type }
        end

        # Whether the comment is held already, and by whom. A second notice may say
        # that it was written under an ad.
        def held
          known = Inclamo::Comment.known(@account.platform, @comment.external_id)
          return unless known
          return :elsewhere unless known.account_id == @account.account_id

          known.update!(from_ad: true, ad_id: @comment.ad_id) if @comment.ad_id.present? && !known.from_ad
          :known
        end

        # A public reply under the same comment that the platform has not
        # answered yet, and that says something else than this comment.
        def reply_in_flight?(post)
          Inclamo::CommentAction.public_replies.pending.where(external_id: nil, updated_at: IN_FLIGHT.ago..)
                                .joins(:comment).where(inclamo_comments: { post_id: post.id })
                                .any? { |action| @account.platform_rules.reply_places(action.comment).include?(@comment.parent_external_id) }
        end

        # The comment this one stands under, read from the platform when no event
        # or poll brought it. One that cannot be read leaves the comment without
        # it; the store's own reply waits for it, since it would have no
        # conversation, unless the platform refuses to show it.
        def parent
          id = @comment.parent_external_id
          return if id.blank?

          find(id) || receive_parent(id)
        rescue Error => e
          raise if @own && !e.is_a?(Error::Refused)

          nil
        end

        def receive_parent(id)
          comment = client.comment(id, post_id: post_id)
          comment.post_external_id = post_id
          self.class.new(@account, comment, source: @source, post: @told, client: client, now: @now).call
          find(id)
        end

        def find(external_id)
          Inclamo::Comment.known(@account.platform, external_id, within: @account.account_id)
        end

        def removed?
          Receiving.removed?(@account.platform, @comment.external_id)
        end

        def post_id
          @comment.original_post_id.presence || @comment.post_external_id
        end

        def fresh?
          Inclamo::Comment.fresh?(written_at: @comment.written_at, first_read_at: @now, started_at: @account.started_at)
        end

        def client
          @client ||= @account.client
        end

        # What the time from the writing of a comment to its place in the
        # helpdesk is measured by.
        def log(result)
          return unless %i[received team_reply].include?(result)

          Receiving.log(:info, "#{@account.platform} comment #{@comment.external_id} #{result} by #{@source}, " \
                               "#{(Time.current - @comment.written_at).round} s after it was written")
        end
      end
    end
  end
end
