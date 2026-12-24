# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # One reading of an account's posts and comments (PollAccountJob): the posts
      # published in the last 30 days, and those the helpdesk holds with a comment
      # in that time, which an event may have named: an older post, or an ad that
      # was never published as one.
      #
      # Each comment goes through Receive or Follow. One that a complete reading
      # of its post no longer holds is taken for deleted after the second such
      # reading in a row, when the platform does not find it by its id either; a
      # reading that was cut or refused says nothing about what it lacks.
      #
      # The reading as a whole succeeds or fails, and the account keeps which: two
      # failures in a row are shown in the section. A post that fails does not
      # keep the others from being read, unless the platform takes no more
      # requests, no longer knows the Page's token, or does not answer several
      # calls in a row: each of them may wait for the client's whole time limit.
      class Poll
        # A list of posts is read as far as this, 50 posts a page.
        MAX_PAGES = 10
        # What ends the whole reading at once.
        STOPPING = [Error::Throttled, Error::Unauthorized, Error::NotConfigured].freeze
        # Calls in a row without an answer that end it too.
        SILENCE = 3

        Target = Struct.new(:external_id, :post, :listed, keyword_init: true) do
          def active_at
            [post&.active_at, listed&.updated_at, listed&.posted_at].compact.max || Time.current
          end
        end

        def initialize(comment_account)
          @account = comment_account
          @started = Time.current
          @silent = 0
        end

        def call
          targets.each do |target|
            break if @stopped

            read(target)
          end
          @failure ? @account.read_failed!(@failure, at: @started) : @account.read_succeeded!(at: @started)
        end

        private

        def client
          @client ||= @account.client
        end

        # --- which posts ----------------------------------------------------

        # The posts to read, the most active first.
        def targets
          listed = listed_posts.index_by(&:external_id)
          posts = @account.posts.active(@started).or(@account.posts.where(external_id: listed.keys)).index_by(&:external_id)
          all = (posts.keys | listed.keys).map { |id| Target.new(external_id: id, post: posts[id], listed: listed[id]) }
          # Instagram's count of a post's comments leaves out those under its ad, so no post is passed over by it.
          all.sort_by(&:active_at).reverse
        end

        # The platform lists the newest first, so a page without a recent post is
        # the last one of interest.
        def listed_posts
          found = []
          after = nil
          MAX_PAGES.times do
            page = client.posts(after: after)
            recent = page.items.select { |post| recent?(post) }
            found.concat(recent)
            after = page.after
            break if after.nil? || recent.empty?
          end
          @account.update!(posts_read_at: @started)
          found
        rescue Error => e
          failed(e)
          found
        end

        # Facebook moves a post's `updated_time` with each comment under it.
        def recent?(post)
          times = [post.posted_at, post.updated_at].compact
          times.empty? || times.max >= @started - Inclamo::CommentPost::ACTIVE_FOR
        end

        # --- one post -------------------------------------------------------

        def read(target)
          asked_at = Time.current
          reading = client.comments(target.external_id)
          reading.error ? failed(reading.error) : @silent = 0
          refresh(target)
          take(reading.comments, target, asked_at)
          post = target.post || @account.posts.find_by(external_id: target.external_id)
          return unless post

          forget_missing(post, reading.comments, asked_at) if reading.complete
          post.update!(comments_read_at: asked_at)
        rescue Error::NotFound => e
          # A post the platform does not list and does not find was deleted there.
          # It says the same of one it may not show, so the comments stay as they are.
          failed(e) if target.listed
        rescue Error => e
          failed(e)
        end

        # The caption, the link and the preview, whose address runs out: from the
        # list with every reading, and once a day for a post that is not in it.
        def refresh(target)
          return unless target.post

          details = target.listed
          if details.nil? && (target.post.comments_read_at.nil? || target.post.comments_read_at < @started.beginning_of_day)
            details = Posts.read(target.external_id, client)
          end
          Posts.save!(@account, target.external_id, details) if details
        end

        # Oldest first, so that a comment comes before what answers it.
        def take(comments, target, asked_at)
          held = Inclamo::Comment.where(platform: @account.platform, account_id: @account.account_id, external_id: comments.map(&:external_id))
                                 .includes(:message, :thread).index_by(&:external_id)
          Follow.still_there(held.values, as_of: asked_at)
          comments.sort_by { |comment| [comment.written_at || asked_at, comment.parent_external_id ? 1 : 0] }.each do |comment|
            take_one(comment, held[comment.external_id], target, asked_at)
          end
        end

        # A comment that cannot be written does not keep the others from it. The
        # error's class only: its message may quote what a person wrote.
        def take_one(comment, held, target, asked_at)
          if held
            Follow.seen(held, comment, as_of: asked_at)
            held.seen_in_reading!
          else
            result = Receive.new(@account, comment, post: target.listed, source: 'poll', client: client).call
            @failure ||= 'author_unknown' if result == :author_unknown
          end
        rescue Error
          raise
        rescue StandardError => e
          Receiving.log(:warn, "comment #{comment.external_id} was not saved: #{e.class.name}")
          @failure ||= 'not_saved'
        end

        def forget_missing(post, comments, asked_at)
          held = post.comments.where(first_read_at: ...asked_at).where.not(external_id: comments.map(&:external_id))
          held.present_on_platform.find_each do |comment|
            break if @stopped

            Follow.removed(comment) if comment.missed_reading! && gone?(comment)
          end
        end

        # A list may leave out a comment that is there.
        def gone?(comment)
          client.comment(comment.external_id)
          comment.seen_in_reading!
          false
        rescue Error::NotFound
          true
        rescue Error => e
          failed(e)
          false
        end

        # --- failures -------------------------------------------------------

        # The first failure is the one the account keeps, as a code of
        # inclamo.comments.errors.
        def failed(error)
          code = NotAllowed.of(error).code
          @failure ||= code == 'outcome_unknown' ? 'platform_unreachable' : code
          @silent = [Error::Timeout, Error::Unavailable].any? { |silence| error.is_a?(silence) } ? @silent + 1 : 0
          @stopped ||= @silent >= SILENCE || STOPPING.any? { |stopping| error.is_a?(stopping) }
          Receiving.log(:warn, "#{@account.platform} account #{@account.external_id} was not read to the end: #{error.class.name} #{error.code}".strip)
        end
      end
    end
  end
end
