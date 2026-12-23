# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The comments under one post, page by page (TiktokClient#comments): the list
      # of them, then the rest of the replies of those that have more than TikTok
      # sent along.
      #
      # TikTok's limits may stop it anywhere (Later). `rest` of its answer then says
      # where, for the next PostReading of the same post to go on: ids and cursors,
      # never what somebody wrote. A comment missing from the whole of it counts as
      # deleted, so `complete` is true only when TikTok showed the end of every list,
      # and `ids` holds what was found from the beginning on.
      class PostReading
        # TikTok sorts the first 500 comments of a post; those beyond come by likes,
        # and may come twice.
        IN_ORDER = 500
        # How many comments of one post have the rest of their replies asked for in one
        # reading: TikTok sends three along with each. Of more than these each reading
        # takes others, by chance, so that every one of them has its turn.
        REPLY_LISTS = 20

        # rest: a Remote::Reading's of the same post, also after a trip through JSON.
        def initialize(client, post_id, max_pages:, rest: nil)
          @client = client
          @post_id = post_id
          @max_pages = max_pages
          # lists: what is still to be read, each the comment whose replies it is (none
          # for the comments themselves), the next page's cursor and the pages it may
          # still have. longer: the comments whose replies follow. whole: whether
          # nothing was left out so far.
          @rest = rest || { 'lists' => [[nil, nil, max_pages]], 'longer' => [], 'ids' => [], 'whole' => true }
          @found = {}
        end

        # The failure of the first call is the caller's; a later one ends the reading
        # with what was read.
        def call
          read(*@rest['lists'].first) while @rest['lists'].any?
          answer(complete: @rest['whole'])
        rescue Later => e
          answer(complete: false, error: e, rest: @rest)
        rescue Error => e
          raise if @found.empty?

          answer(complete: false, error: e)
        end

        private

        def answer(**more)
          Remote::Reading.new(comments: @found.values, ids: @rest['ids'], **more)
        end

        def read(comment_id, cursor, pages_left)
          page = comment_id ? @client.replies_page(@post_id, comment_id, after: cursor) : comments_page(cursor)
          keep(page.items)
          @rest['lists'].shift
          return @rest['lists'].unshift([comment_id, page.after, pages_left - 1]) if page.after && pages_left > 1

          @rest['whole'] = false if page.after
          begin_replies unless comment_id
        rescue Error::Refused
          raise unless comment_id

          # Deleted since the list was made, for one.
          @rest['lists'].shift
          @rest['whole'] = false
        end

        # TikTok does not list the replies to a hidden comment.
        def comments_page(cursor)
          @client.comments_page(@post_id, after: cursor) do |comment|
            if comment.hidden
              @rest['whole'] = false
            else
              @rest['longer'] |= [comment.external_id]
            end
          end
        end

        def keep(comments)
          comments.each { |comment| @found[comment.external_id] = comment }
          @rest['ids'] |= comments.map(&:external_id)
        end

        def begin_replies
          longer = @rest['longer']
          @rest['whole'] = false if @rest['ids'].size > IN_ORDER || longer.size > REPLY_LISTS
          @rest['lists'] = longer.sample(REPLY_LISTS).map { |comment_id| [comment_id, nil, @max_pages] }
          @rest['longer'] = []
        end
      end
    end
  end
end
