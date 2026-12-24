# frozen_string_literal: true

module Inclamo
  module Meta
    # The stored comments that Meta's lists did not show in a refresh
    # (CommentRefresh): asks for a few of them by themselves, to learn what
    # became of them and, on Instagram, what was said under them since.
    class UnlistedComments
      ASKED_FOR = 5 # comments in one refresh, and as many discussions

      # The comment a discussion on Instagram stands under.
      FIRST = 'COALESCE(parent_external_id, external_id)'
      # The longer nobody has spoken in a discussion, the more rarely it is read.
      DUE = <<~SQL.squish
        EXTRACT(EPOCH FROM CAST(:now AS timestamp) - MIN(COALESCE(asked_at, created_at)))
          / GREATEST(EXTRACT(EPOCH FROM CAST(:now AS timestamp) - MAX(written_at)), 1) DESC
      SQL

      def initialize(setup, reader, intake, began_at:, deadline:)
        @setup = setup
        @reader = reader
        @intake = intake
        @began_at = began_at
        @deadline = deadline
        @posts = setup.posts.index_by(&:publication_id)
        @shown = {} # { publication id => ids of the comments in its list }
        @talked = Set.new # publications Meta showed a shopper's comment of
        @missing = []
        @gone = []
      end

      # One reading of a publication (CommentReader#newest): remembers which of
      # the stored comments it should have shown and did not.
      def listed(publication_id, comments, since, cut_off)
        see(publication_id, comments)
        @shown[publication_id] = comments.map(&:external_id)
        post = @posts[publication_id]
        return unless post

        stored = @setup.comments.where(thread_id: post.threads.select(:id), created_at: ..@began_at).where.not(external_id: @shown[publication_id])
        expected = instagram? ? stored.where(parent_external_id: @shown[publication_id] - cut_off) : written_after(since, stored)
        @missing.concat(expected.where.not(state: 'deleted').order(Arel.sql('asked_at NULLS FIRST'), :id).limit(ASKED_FOR))
      end

      # Meta leaves out of a list also what is only hidden or held back, so its
      # word about the comment itself is asked for. Raises Error when it is no
      # use to go on; whoever was asked about longest ago comes first.
      def ask
        in_turn(discussions) { |first_id| read_discussion(first_id) }
        in_turn(@missing.uniq.sort_by { |one| one.asked_at.to_i }.first(ASKED_FOR)) { |comment| look_for(comment) }
      end

      # Meta says the same of a comment that was deleted and of one it does not
      # show to this access any more, and what is removed here never comes back:
      # what may only be withheld stays. Answers what stands in the way when
      # Meta shows nothing of any shopper's, or nil.
      def remove_gone
        gone = @gone.uniq.group_by { |comment| comment.thread.post.publication_id }
        deleted, withheld = gone.partition { |publication_id, _| deleted_under?(publication_id) }
        deleted.flat_map(&:last).each { |comment| @intake.remove(comment.external_id, at: Time.current) }
        Error::PERMISSION if withheld.any? && @talked.empty?
      end

      # Reads one discussion on Instagram again. Whether it is known as a whole
      # now, down to the last reply.
      def read_discussion(first_id)
        stored = @setup.comments.discussion(first_id).where.not(state: 'deleted').to_a
        return false if stored.empty?

        post = stored.first.thread.post
        comments, whole = asking(stored) { @reader.discussion(first_id, post.publication_id) }
        unless comments
          @gone.concat(stored)
          return false
        end

        see(post.publication_id, comments)
        miss(stored, comments) if whole
        @intake.keep(post, comments) && whole
      end

      private

      def instagram?
        @setup.network == 'instagram'
      end

      def written_after(since, stored)
        since ? stored.where('written_at > ?', since) : stored.none
      end

      def see(publication_id, comments)
        @talked << publication_id if comments.any? { |one| one.author_id != @setup.source_id }
      end

      # Replies that are not among all those of a discussion. While there is no
      # time left to ask for them, the discussion is the next one to be read.
      def miss(stored, comments)
        shown = comments.map(&:external_id)
        lost = stored.reject { |one| shown.include?(one.external_id) }
        @missing.concat(lost)
        asked(lost, at: nil)
      end

      # The first comments of the discussions no list showed. A list has the
      # newest alone, and what is said under an older one, or that it was
      # deleted, is seen in no other way.
      def discussions
        return [] unless instagram?

        due = MetaComment.sanitize_sql_array([DUE, { now: Time.current }])
        @setup.comments.where.not(state: 'deleted').where("#{FIRST} NOT IN (?)", ['', *@shown.values.flatten])
              .group(Arel.sql(FIRST)).order(Arel.sql(due)).limit(ASKED_FOR).pluck(Arel.sql(FIRST))
      end

      # One that Meta refuses does not stop the others; its silence does.
      def in_turn(list)
        list.each do |one|
          @deadline.left # Raises when the time is up.
          yield one
        rescue Error => e
          raise if e.silent? || e.status == Error::RECONNECT

          Rails.logger.warn("Inclamo: a comment of #{@setup.source} was not read. #{e.message}")
        end
      end

      def look_for(comment)
        found = asking([comment]) { @reader.one(comment.external_id) }
        return @gone << comment unless found

        post = comment.thread.post
        see(post.publication_id, [found])
        @intake.keep(post, [found])
      end

      # Whatever came of it, the others have their turn first now.
      def asking(comments)
        yield
      ensure
        asked(comments, at: Time.current)
      end

      def asked(comments, at:)
        MetaComment.where(id: comments.map(&:id)).update_all(asked_at: at) # rubocop:disable Rails/SkipsModelValidations
      end

      # Whether a comment that Meta does not find under this publication was
      # deleted: it shows others there, or counts no more than it shows. Where
      # it does not count, it has to show some shopper's comment elsewhere.
      def deleted_under?(publication_id)
        return true if @talked.include?(publication_id)

        counted = @reader.counted(publication_id)
        counted ? counted <= @shown.fetch(publication_id, []).size : @talked.any?
      end
    end
  end
end
