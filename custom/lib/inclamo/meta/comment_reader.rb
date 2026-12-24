# frozen_string_literal: true

module Inclamo
  module Meta
    # Reads the comments of one setup (MetaCommentSource) from Meta, with the
    # token of its own inbox. Meta gives a source's publications together with
    # the newest comments under each, so that one call sees them all; what does
    # not fit is read further by one page. Raises Error.
    class CommentReader
      FACEBOOK = 'id,message,from{id,name},created_time,parent{id,from{id,name}},is_hidden,attachment{type},permalink_url,message_tags'
      INSTAGRAM = 'id,text,username,from{id,username},timestamp,hidden,parent_id'
      # Without them Facebook leaves out the replies and begins with the oldest.
      FACEBOOK_LIST = { filter: 'stream', order: 'reverse_chronological' }.freeze
      PER_ANSWER = 25
      LIST_PAGES = 2
      # Before every comment there is.
      ALWAYS = Time.utc(2000).freeze
      # What was written while a list was being read is looked for once more.
      OVERLAP = 1.minute

      def initialize(setup, deadline:)
        @setup = setup
        @deadline = deadline
        @client = Client.new
        @source = Source.new(network: setup.network, external_id: setup.source_id, inbox: setup.inbox)
        # Instagram's only list, and the one of a Page that Meta reports comments by.
        @listing = Listing.of(@source).first
      end

      # What Meta lets this inbox do with the comments now (CommentAccess).
      def access
        channel = @setup.inbox.channel
        CommentAccess.of(@source, GrantsReader.read([channel], deadline: @deadline).fetch(channel.id))
      end

      # The newest publications, each as [Publication, its RemoteComments, since
      # when the comments are all here (nil: nobody knows), the ids of those
      # with more replies than are here]. On Instagram `since` is about the
      # first-level comments, whose replies are lists of their own.
      # Yields them as they are read: what came before a failure is not lost.
      def newest
        return to_enum(:newest) unless block_given?

        after = nil
        LIST_PAGES.times do
          list = ask(@listing.path, fields: publication_fields, limit: PER_ANSWER, after: after)
          items(list).each do |item|
            reading = reading(item)
            yield reading if reading
          end
          break unless (after = cursor(list))
        end
      end

      # The same of one publication; nil when it is not a post or Reel.
      def of_post(publication_id)
        reading(ask(publication_id, fields: publication_fields))
      end

      # One publication without its comments.
      def publication(publication_id)
        @listing.publications([ask(publication_id, fields: @listing.fields)]).first
      end

      # A Page's Reels that Meta may leave out of its posts.
      def reels
        return [] unless facebook?

        listing = Listing.new(@source, 'reels')
        listing.publications(items(ask(listing.path, fields: listing.fields, limit: PER_ANSWER))).select(&:bindable?)
      end

      # A comment on Instagram with the replies under it: [the RemoteComments,
      # whether these are all]. Nil when it is deleted.
      def discussion(comment_id, publication_id)
        item = ask_for_one(comment_id, instagram_fields)
        return unless item

        under, more = replies(item)
        [in_thread(item, under, publication_id), !more]
      end

      # How many comments Meta counts under a publication, whether or not it
      # shows them to this access. Nil when it does not say.
      def counted(publication_id)
        item = ask_for_one(publication_id, facebook? ? 'comments.filter(stream).limit(1).summary(true)' : 'comments_count')
        return 0 unless item

        facebook? ? item.dig('comments', 'summary', 'total_count') : item['comments_count']
      rescue Error => e
        raise if e.silent?
      end

      # Up to when the comments under a publication have all been read before.
      def known_until(publication_id)
        @read_until ||= @setup.posts.where.not(read_until: nil).pluck(:publication_id, :read_until).to_h
        read_until = @read_until[publication_id]
        read_until ? [read_until - OVERLAP, @setup.activated_at].max : @setup.activated_at
      end

      # One comment, nil when it is deleted.
      def one(comment_id)
        item = ask_for_one(comment_id, facebook? ? FACEBOOK : "#{INSTAGRAM},media{id}")
        return unless item

        # A Page's comment has the short id of its post in its own. Instagram
        # names the parent of a reply and not who wrote it.
        comment = if facebook?
                    RemoteComment.of_facebook(item, "#{@setup.source_id}_#{comment_id.split('_').first}")
                  else
                    parent = ask_for_one(item['parent_id'], INSTAGRAM) if item['parent_id']
                    RemoteComment.of_instagram(item, item.dig('media', 'id'), parent: parent)
                  end
        comment || raise(Error, Error::UNAVAILABLE)
      end

      private

      def facebook?
        @source.network == 'facebook'
      end

      def ask(path, **params)
        @client.object(path, params: params.compact, token: @source.token, time_limit: @deadline.left)
      end

      def items(list)
        Array.wrap(list&.dig('data')).grep(Hash)
      end

      def cursor(list)
        paging = list&.dig('paging')
        paging.dig('cursors', 'after') if paging.is_a?(Hash) && paging['next'].present?
      end

      def publication_fields
        comments = facebook? ? ".filter(stream).order(reverse_chronological){#{FACEBOOK}}" : "{#{instagram_fields}}"
        "#{@listing.fields},comments.limit(#{PER_ANSWER})#{comments}"
      end

      def instagram_fields
        "#{INSTAGRAM},replies.limit(#{PER_ANSWER}){#{INSTAGRAM}}"
      end

      def reading(item)
        publication = @listing.publications([item]).first
        [publication, *(facebook? ? facebook_comments(item) : instagram_comments(item))] if publication
      end

      # One list, the newest first.
      def facebook_comments(item)
        read = ->(list) { items(list).filter_map { |one| RemoteComment.of_facebook(one, item['id']) } }
        comments = read.call(item['comments'])
        after = cursor(item['comments'])
        if after && more_to_see?(comments.last)
          list = ask("#{item['id']}/comments", fields: FACEBOOK, **FACEBOOK_LIST, limit: Client::PER_PAGE, after: after)
          comments += read.call(list)
          after = cursor(list)
        end
        [comments, since(comments.last, after), []]
      end

      # Since when a list that begins with the newest holds them all.
      def since(oldest, after)
        after ? oldest&.written_at : ALWAYS
      end

      # First-level comments, the newest first, each with its replies, in an
      # order Meta does not document.
      def instagram_comments(item)
        first_level, since = first_level(item)
        cut_off = []
        comments = first_level.flat_map do |one|
          under, more = replies(one)
          cut_off << one['id'].to_s if more
          in_thread(one, under, item['id'])
        end
        [comments, since, cut_off]
      end

      # [the comments under a publication, since when they are all here]
      def first_level(item)
        found = items(item['comments'])
        after = cursor(item['comments'])
        oldest = -> { RemoteComment.of_instagram(found.last, item['id']) if found.any? }
        if after && more_to_see?(oldest.call)
          list = ask("#{item['id']}/comments", fields: instagram_fields, limit: PER_ANSWER, after: after)
          found += items(list)
          after = cursor(list)
        end
        [found, since(oldest.call, after)]
      end

      # [the replies under a comment, whether Meta has still more]
      def replies(comment)
        after = cursor(comment['replies'])
        return [items(comment['replies']), false] unless after

        list = ask("#{comment['id']}/replies", fields: INSTAGRAM, limit: Client::PER_PAGE, after: after)
        [items(comment['replies']) + items(list), cursor(list).present?]
      end

      def in_thread(comment, replies, publication_id)
        [RemoteComment.of_instagram(comment, publication_id),
         *replies.map { |reply| RemoteComment.of_instagram(reply, publication_id, parent: comment) }].compact
      end

      # Whether comments the helpdesk wants may stand behind the oldest shown.
      # That this one is known says nothing of those: a notice and a reply of
      # the helpdesk itself are stored alone, before what was written earlier.
      def more_to_see?(oldest)
        oldest && oldest.written_at >= known_until(oldest.publication_id)
      end

      def ask_for_one(comment_id, fields)
        ask(comment_id, fields: fields)
      rescue Error => e
        raise unless e.gone?
      end
    end
  end
end
