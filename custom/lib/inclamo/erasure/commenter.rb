# frozen_string_literal: true

module Inclamo
  module Erasure
    # A person who commented under the posts of a store and asks for the
    # helpdesk's copy to be deleted (capability meta-comment-intake). Meta names
    # them by an id of its own, so they are found by the link to a comment, or
    # by the name beside the link to the post; the operator chooses whom.
    #
    # What stays is an empty mark of each comment: it is still at Meta, and
    # without the mark the next refresh would bring it back.
    class Commenter
      class << self
        # The threads the request may be about, the latest first. A link to a
        # comment names one person and needs no name.
        def find(link: nil, name: nil)
          found = Inclamo::MetaCommentThread.includes(:source, :post, :comments).order(last_comment_at: :desc)
          number = comment_in(link)
          return found.where(id: numbered(number).select(:thread_id)) if number
          return found.none if name.blank?

          found = found.where('lower(author_name) = ?', name.strip.delete_prefix('@').downcase)
          link.blank? ? found : found.select { |thread| place(thread.post.permalink) == place(link) }
        end

        # Everything this person wrote under the posts of every store here, what
        # the stores answered them and what the AI was going to. How many threads
        # that were.
        def erase(thread)
          setups = Inclamo::MetaCommentSource.where(network: thread.source.network)
          theirs = Inclamo::MetaCommentThread.where(author_key: thread.author_key, meta_comment_source_id: setups.select(:id)).includes(:source).to_a
          theirs.group_by(&:source).each { |setup, threads| setup.with_lock { threads.each { |one| empty(one) } } }
          theirs.size
        end

        private

        # rubocop:disable Rails/SkipsModelValidations
        def empty(thread)
          now = Time.current
          Inclamo::MetaCommentAction.where(comment_id: thread.comments.select(:id)).update_all(text: nil, updated_at: now)
          thread.comments.update_all(state: 'deleted', text: nil, attachment_type: nil, permalink: nil, updated_at: now)
          empty_turns(thread, now)
          thread.update!(author_name: nil, author_key: "erased:#{SecureRandom.uuid}")
        end

        # Those that are not at Meta yet end, since their comment is gone. The
        # thread is held: a decision or an approval that comes at this moment
        # writes nothing any more.
        def empty_turns(thread, now)
          thread.with_lock do
            thread.turns.end_overtaken
            thread.turns.update_all(text: nil, updated_at: now)
          end
        end
        # rubocop:enable Rails/SkipsModelValidations

        # Facebook's id of a comment is the post's number and its own.
        def numbered(number)
          Inclamo::MetaComment.where(external_id: number).or(Inclamo::MetaComment.where('external_id LIKE ?', "%\\_#{number}"))
        end

        # Facebook's link to a comment has its number, or that and the post's
        # written in Base64 ("comment:<post>_<comment>").
        def comment_in(link)
          query = Rack::Utils.parse_query(URI.parse(link.to_s.strip).query)
          id = (query['reply_comment_id'] || query['comment_id']).to_s
          id = Base64.decode64(id).force_encoding(Encoding::UTF_8).scrub[/\Acomment:\d+_(\d+)\z/, 1].to_s unless id.match?(/\A\d+\z/)
          id.presence
        rescue URI::InvalidURIError
          nil
        end

        # The same post, however its address was copied.
        def place(link)
          uri = URI.parse(link.to_s.strip)
          [uri.host.to_s.sub(/\A(www|m|web)\./, ''), uri.path.to_s.chomp('/')]
        rescue URI::InvalidURIError
          nil
        end
      end
    end
  end
end
