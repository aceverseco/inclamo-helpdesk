# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # A reading of a TikTok account (Poll). TikTok counts the calls of a minute, so
      # it may last minutes, most of them waiting, and a thread that slept them away
      # would be missing where the messages of every account are sent. So it stops
      # where a call may not be made yet and answers a Pause; PollAccountJob gives its
      # thread back and goes on later with what the Pause says is left.
      #
      # What TikTok does otherwise than the others:
      # - its list may still hold a comment an event has reported as deleted;
      # - it lists no replies under a hidden comment, whatever number it gives;
      # - which code it answers for a post that is gone, its pages do not say.
      class TiktokPoll < Poll
        # A reading gives up after this, with its waits: less than PollAccountJob
        # holds its lock.
        READING_TIME = 8.minutes
        # The least a reading waits, so that several calls are free again.
        LEAST_WAIT = 20.seconds

        # `wait`: seconds. `rest`: when the reading began, its first failure, the ids of
        # the posts left, and where within the first of them it stopped. It goes
        # through JSON.
        Pause = Struct.new(:wait, :rest, keyword_init: true)

        def initialize(comment_account, rest: nil)
          super(comment_account)
          @rest = rest || {}
          @started = Time.zone.parse(@rest['started']) if @rest['started']
          @failure = @rest['failure']
        end

        # A Pause, or anything else once the reading is over.
        def call
          posts = targets
          until posts.empty? || @stopped || @later
            read(posts.first)
            posts.shift unless @later
          end
          return pause(posts) if @later && !@stopped

          @failure ? @account.read_failed!(@failure, at: @started) : @account.read_succeeded!(at: @started)
        end

        private

        def client
          @client ||= @account.client(reading: true)
        end

        # A list of posts that was cut is made again.
        def pause(posts)
          left = posts.map(&:external_id) if @listed
          Pause.new(wait: @later, rest: { 'started' => @started.iso8601(6), 'failure' => @failure, 'posts' => left || @rest['posts'], 'post' => @post || @rest['post'] })
        end

        def targets
          found = super
          return found if @later

          @listed = true
          left = @rest['posts']
          left ? found.select { |target| left.include?(target.external_id) }.sort_by { |target| left.index(target.external_id) } : found
        end

        # As Poll does it, but for a post that was begun before and one that is not
        # read to its end now.
        def read(target)
          begun = @rest['post'] if @rest.dig('post', 'id') == target.external_id
          asked_at = Time.current
          began_at = begun ? Time.zone.parse(begun['asked_at']) : asked_at
          reading = client.comments(target.external_id, rest: begun && begun['reading'])
          reading.error ? failed(reading.error) : @silent = 0
          @post = { 'id' => target.external_id, 'asked_at' => began_at.iso8601(6), 'reading' => reading.rest } if @later
          refresh(target)
          take(reading.comments, target, asked_at)
          finish(target, reading, began_at) unless @later
        rescue Error::Refused => e
          # A post TikTok neither lists nor lets be read was deleted or closed there.
          return failed(e) if target.listed || e.is_a?(Error::PermissionMissing)

          Receiving.log(:info, "tiktok post #{target.external_id} is not listed and was not read: #{e.class.name} #{e.code}")
        rescue Error => e
          failed(e)
        end

        def finish(target, reading, began_at)
          post = target.post || @account.posts.find_by(external_id: target.external_id)
          return unless post

          forget_missing(post, reading.ids, began_at) if reading.complete
          post.update!(comments_read_at: began_at)
        end

        # An event that says that a comment was deleted is the last word about it.
        def take(comments, target, asked_at)
          deleted = Inclamo::TiktokCommentState.where(external_id: comments.map(&:external_id), state: Inclamo::TiktokCommentState::DELETED).pluck(:external_id)
          there = comments.reject { |comment| deleted.include?(comment.external_id) }
          super(there, target, asked_at)
          Comments::Tiktok::SuppressedReplies.read(there.select { |comment| comment.author_id == @account.external_id })
        end

        # Its parent could not be asked for now, and it is the store's own: the next
        # reading finds it again.
        def take_one(comment, *)
          super
        rescue Comments::Tiktok::Later
          Receiving.log(:info, "tiktok comment #{comment.external_id} is left to the next reading")
        end

        def forget_missing(post, ids, asked_at)
          held = post.comments.where(first_read_at: ...asked_at).where.not(external_id: ids)
          held.present_on_platform.find_each do |comment|
            break if @stopped

            Follow.removed(comment) if !under_hidden?(comment) && comment.missed_reading! && gone?(comment)
          end
        end

        # The list is asked for the comment alone. When TikTok's limits leave no call
        # for that now, the next reading that misses the comment asks.
        def gone?(comment)
          client.comment(comment.external_id)
          comment.seen_in_reading!
          false
        rescue Comments::Tiktok::NotListed, Error::NotFound
          true
        rescue Comments::Tiktok::Later
          false
        rescue Error => e
          failed(e)
          false
        end

        def under_hidden?(comment)
          above = @account.platform_rules.reply_target(comment)
          above != comment.external_id && Inclamo::Comment.known(TIKTOK, above, within: @account.account_id)&.hidden?
        end

        # Remembers how long to wait, while the reading has the time for it.
        def failed(error)
          wait = [error.wait, LEAST_WAIT].max.ceil if error.is_a?(Comments::Tiktok::Later)
          return super unless wait && Time.current + wait < @started + READING_TIME

          @later = wait
        end
      end
    end
  end
end
