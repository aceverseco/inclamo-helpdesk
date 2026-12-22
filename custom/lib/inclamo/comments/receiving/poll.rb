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
      # reading in a row; a reading that was cut or refused says nothing about
      # what it lacks.
      #
      # The reading as a whole succeeds or fails, and the account keeps which: two
      # failures in a row are shown in the section. A post that fails does not
      # keep the others from being read, unless the platform takes no more
      # requests or no longer knows the Page's token.
      class Poll
        # A list of posts is read as far as this, 50 posts a page.
        MAX_PAGES = 10
        # What ends the whole reading at once.
        STOPPING = [Error::Throttled, Error::Unauthorized, Error::NotConfigured].freeze

        Target = Struct.new(:external_id, :post, :listed, keyword_init: true) do
          def active_at
            [post&.active_at, listed&.updated_at, listed&.posted_at].compact.max || Time.current
          end
        end

        def initialize(comment_account)
          @account = comment_account
          @started = Time.current
        end

        def call
          targets.each do |target|
            break if @stopped

            read(target)
          end
          @failure ? @account.read_failed!(@failure, at: @started) : @account.read_succeeded!(at: @started)
        end

        private

        # On TikTok a reading waits for the platform's limits.
        def client
          @client ||= @account.platform == TIKTOK ? @account.client(reading: true) : @account.client
        end

        # --- which posts ----------------------------------------------------

        # The posts to read, the most active first.
        def targets
          listed = listed_posts.index_by(&:external_id)
          posts = @account.posts.active(@started).or(@account.posts.where(external_id: listed.keys)).index_by(&:external_id)
          all = (posts.keys | listed.keys).map { |id| Target.new(external_id: id, post: posts[id], listed: listed[id]) }
          # Instagram counts a post's comments: one without any is not asked for them.
          all.reject { |target| target.post.nil? && target.listed.comments_count == 0 }.sort_by(&:active_at).reverse # rubocop:disable Style/NumericPredicate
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
          failed(reading.error) if reading.error
          refresh(target)
          take(reading.comments, target, asked_at)
          post = target.post || @account.posts.find_by(external_id: target.external_id)
          return unless post

          forget_missing(post, reading.comments, asked_at) if reading.complete
          post.update!(comments_read_at: asked_at)
        rescue Error::NotFound => e
          # A post the platform does not list and does not find was deleted there.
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
          held = Inclamo::Comment.where(platform: @account.platform, external_id: comments.map(&:external_id)).index_by(&:external_id)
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
          held.present_on_platform.find_each { |comment| Follow.removed(comment) if comment.missed_reading! }
          # Instagram sends no event of a deletion, so the mark of one the store
          # made is written here.
          held.deleted_by_store.find_each { |comment| Display.refresh!(comment) }
        end

        # --- failures -------------------------------------------------------

        # The first failure is the one the account keeps, as a code of
        # inclamo.comments.errors.
        def failed(error)
          code = NotAllowed.of(error).code
          @failure ||= code == 'outcome_unknown' ? 'platform_unreachable' : code
          @stopped ||= STOPPING.any? { |stopping| error.is_a?(stopping) }
          Receiving.log(:warn, "#{@account.platform} account #{@account.external_id} was not read to the end: #{error.class.name} #{error.code}".strip)
        end
      end
    end
  end
end
