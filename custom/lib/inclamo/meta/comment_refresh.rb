# frozen_string_literal: true

module Inclamo
  module Meta
    # Asks Meta for the comments of one setup (MetaCommentSource). It has to do
    # alone what Meta's notices only do sooner: Instagram sends none before Meta
    # has approved the app, and one may always be lost.
    class CommentRefresh
      TIME_LIMIT = 30 # seconds for all the calls together
      LOCKED_FOR = 90 # seconds
      NOT_AGAIN_FOR = 20.seconds
      MORE_POSTS = 10 # publications read by themselves

      # Records with the setup when Meta was asked and what stood in the way,
      # and never raises that. Nothing happens while somebody else is at it or,
      # unless it is a person who asks (`force`), right after the last time.
      def self.call(setup, deadline: Deadline.new(TIME_LIMIT), force: false)
        return unless setup.wanted?
        return if !force && setup.refreshed_at && setup.refreshed_at > NOT_AGAIN_FOR.ago

        key = "inclamo:meta:comments:#{setup.id}"
        owner = SecureRandom.hex(8)
        return unless ::Redis::Alfred.set(key, owner, nx: true, ex: LOCKED_FOR)

        begin
          new(setup, deadline).call
        rescue ActiveRecord::RecordNotFound
          nil # The setup went meanwhile, with its inbox.
        ensure
          ::Redis::Alfred.delete_if_equals(key, owner)
        end
      end

      # For a person who was not told whether a reply to this comment is out:
      # reads the place where it would stand, whoever else is at the source, and
      # settles the reply when it is there. Whether Meta showed that place: only
      # then may a reply that is still unknown be sent once more.
      def self.look_for_reply(comment, deadline: Deadline.new(TIME_LIMIT))
        new(comment.source, deadline).look_for_reply(comment)
      end

      def initialize(setup, deadline)
        @setup = setup
        @deadline = deadline
        @began_at = Time.current
        @reader = CommentReader.new(setup, deadline: deadline)
        @intake = CommentIntake.new(setup, as_of: @began_at)
        @unlisted = UnlistedComments.new(setup, @reader, @intake, began_at: @began_at, deadline: deadline)
        @seen = []
        @read = []
      end

      def call
        problem = read
        # rubocop:disable Rails/SkipsModelValidations
        @setup.posts.where(publication_id: @read).update_all(read_until: @began_at)
        # rubocop:enable Rails/SkipsModelValidations
        @setup.update!(refreshed_at: Time.current, refresh_problem: problem)
      end

      def look_for_reply(comment)
        sent_at = comment.actions.where(kind: 'reply', external_id: nil, state: %w[sending unknown]).minimum(:created_at)
        return true unless sent_at

        @reader.access.receive.present? && place_shown?(comment, sent_at)
      rescue Error => e
        log(e)
        false
      end

      private

      # What stands in the way of new comments, nil when nothing does.
      def read
        access = @reader.access
        return access.status unless access.receive

        @reader.newest { |reading| take(*reading) }
        read_further
        withheld = @unlisted.remove_gone
        @problem || withheld
      rescue Error => e
        log(e)
        e.status
      end

      # One reading of a publication (CommentReader#newest). False when it could
      # not be written.
      def take(publication, comments, since, cut_off)
        @seen << publication.id
        @unlisted.listed(publication.id, comments, since, cut_off)
        unless @intake.keep(publication, comments)
          @problem = Error::UNAVAILABLE
          return false
        end

        @read << publication.id if since && since <= @reader.known_until(publication.id)
        true
      end

      # Older publications and single comments come after the newest and are read
      # as far as Meta lets them; the next refresh goes on.
      def read_further
        read_more
        @unlisted.ask
      rescue Error => e
        log(e)
      end

      def read_more
        more_posts.each do |publication_id|
          reading = @reader.of_post(publication_id)
          take(*reading) if reading
        rescue Error => e
          raise if over?(e)

          log(e)
          @deadline.left # Raises when the time is up.
          @unlisted.listed(publication_id, [], CommentReader::ALWAYS, []) if e.gone?
        end
      end

      # Whether Meta would refuse the next call too. That it fails on one
      # publication says nothing of the others.
      def over?(error)
        [Error::RATE_LIMITED, Error::RECONNECT].include?(error.status)
      end

      # Publications the list did not show: those somebody talks under, those
      # the team bound something to and a Page's Reels, the latest first.
      def more_posts
        talked = @setup.comments.where.not(state: 'deleted').joins(thread: :post).group('inclamo_meta_comment_posts.publication_id')
        bound = MetaPostBinding.where(account_id: @setup.account_id, network: @setup.network, source_id: @setup.source_id).select(&:chosen?)
        found = [*talked.maximum(:written_at), *bound.map { |one| [one.publication_id, one.updated_at] },
                 *reels.map { |one| [one.id, one.published_at] }]
        (found.sort_by(&:last).reverse.map(&:first).uniq - @seen).first(MORE_POSTS)
      end

      def reels
        @reader.reels
      rescue Error => e
        raise if over?(e)

        log(e)
        []
      end

      # A reply stands in the list of its post, on Instagram in its discussion.
      # What was written before the last whole reading was seen by that.
      def place_shown?(comment, sent_at)
        return @unlisted.read_discussion(comment.parent_external_id || comment.external_id) if @setup.network == 'instagram'

        publication, comments, since, cut_off = @reader.of_post(comment.thread.post.publication_id)
        return false unless publication && take(publication, comments, since, cut_off)

        since.present? && since <= [@reader.known_until(publication.id), sent_at - CommentIntake::CLOCKS].max
      end

      def log(error)
        Rails.logger.warn("Inclamo: comments of #{@setup.source} were not all read. #{error.message}")
      end
    end
  end
end
