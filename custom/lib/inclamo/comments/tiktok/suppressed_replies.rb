# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # Replies of the helpdesk that TikTok took and does not show. TikTok takes
      # many similar replies in a short time for spam and hides them without an
      # error; what tells it is that no event makes such a reply public ("Reply to an
      # existing comment", note on spam). So a reply without that event WAIT after it
      # was sent counts as suppressed: its card says hidden, and a line in the
      # conversation says why.
      #
      # An event may be lost: a reply that the last reading of its post shows as public
      # is not marked. An event may be late, and a later reading may find the reply
      # public: then the mark is taken back, with a line of its own. Where TikTok's
      # events do not come to this installation their absence says nothing, and nothing
      # is marked.
      module SuppressedReplies
        WAIT = 15.minutes
        # A reply is looked after for this long.
        LOOKED_AFTER = 1.day

        module_function

        # SuppressedRepliesJob, every five minutes.
        def check(now = Time.current)
          silent(now).find_each { |action| suppressed!(action) }
          found_public.find_each { |state| public_again(state) }
        end

        # How many of the account's last replies count as suppressed: a sign for
        # whoever sends many of them.
        def among_last(comment_account, count)
          last = replies.where(inclamo_comment_posts: { comment_account_id: comment_account.id }).order(settled_at: :desc, id: :desc).limit(count)
          Inclamo::TiktokCommentState.suppressed.where(external_id: last.pluck(:external_id)).count
        end

        # What a reading of a post says of the store's own comments (Remote::Comment).
        def read(comments)
          awaited = replies.where(external_id: comments.map(&:external_id), settled_at: LOOKED_AFTER.ago..).preload(comment: :post).index_by(&:external_id)
          comments.each do |comment|
            action = awaited[comment.external_id]
            next if action.nil? || comment.hidden.nil?

            Inclamo::TiktokCommentState.read!(comment_account_id: action.comment.post.comment_account_id, external_id: comment.external_id, shown: !comment.hidden)
          end
        end

        # An event or a reading says that the comment is public.
        def public_again(state)
          return unless state.lift!

          action = replies.find_by(external_id: state.external_id)
          return unless action

          own_comment(action)&.then { |own| own.visible! if own.hidden? }
          say(action, 'shown')
        end

        # Published replies whose account hears TikTok's events since before them, that
        # neither an event nor a reading made public, and that no event deleted.
        def silent(now)
          answered = Inclamo::TiktokCommentState.where.not(public_at: nil).or(Inclamo::TiktokCommentState.suppressed)
                                                .or(Inclamo::TiktokCommentState.where(state: Inclamo::TiktokCommentState::DELETED))
          replies.where(settled_at: (now - LOOKED_AFTER)..(now - WAIT)).where.not(external_id: answered.select(:external_id))
                 .joins('INNER JOIN inclamo_comment_authorizations authorizations ON authorizations.comment_account_id = inclamo_comment_posts.comment_account_id')
                 .where('authorizations.webhook_since <= inclamo_comment_actions.settled_at')
        end

        # A mark whose reply a reading of the post found public since.
        def found_public
          public_replies = Inclamo::Comment.where(platform: TIKTOK, own: true, state: Inclamo::Comment::VISIBLE)
          Inclamo::TiktokCommentState.suppressed.where(external_id: public_replies.select(:external_id))
        end

        def replies
          Inclamo::CommentAction.public_replies.done.where.not(external_id: nil)
                                .joins(comment: :post).where(inclamo_comments: { platform: TIKTOK })
        end

        def suppressed!(action)
          own = own_comment(action)
          return if own.nil? || own.deleted_on_platform?
          return unless Inclamo::TiktokCommentState.suppress!(comment_account_id: action.comment.comment_account.id, external_id: action.external_id)

          own.hidden!
          say(action, 'suppressed')
          Receiving.log(:warn, "tiktok reply #{action.external_id} was not made public within #{WAIT.in_minutes.to_i} minutes")
        end

        def own_comment(action)
          Inclamo::Comment.known(TIKTOK, action.external_id)
        end

        def say(action, what)
          conversation = action.message&.conversation || action.comment.thread&.conversation
          return unless conversation

          text = I18n.t("inclamo.comments.tiktok.reply_#{what}", locale: Mapping.locale(conversation.account), text: action.content.to_s.squish.truncate(80))
          conversation.messages.create!(account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: :activity, content: text)
        end
        private_class_method :silent, :found_public, :replies, :suppressed!, :own_comment, :say
      end
    end
  end
end
