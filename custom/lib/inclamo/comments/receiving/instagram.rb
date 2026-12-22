# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # The comments of an Instagram professional account (Meta's Instagram
      # webhook reference: field "comments"). There is one event, for a comment
      # just written; edits, hides and deletions are found by the polls.
      #
      # Comments during a live video come in a field of their own and are left
      # out: they can be read and answered only while the video is on air.
      class Instagram
        FIELD = 'comments'
        # Meta's word for the surface of an ad's media.
        AD = 'AD'
        # How long the account's own name is trusted before it is read again.
        NAME_KEPT = 1.hour

        # Receiving::Change, or nil. Meta's pages call the comment's id `id` in
        # one place and `comment_id` in another, so both are read. The event
        # does not say when the comment was written: it is sent at once, so its
        # own time stands for it.
        def change(entry, change)
          value = change['value']
          return unless change['field'] == FIELD && value.is_a?(Hash)

          Change.new(kind: :written, comment: comment_of(value, entry), post: post_of(value['media'].to_h))
        end

        # Whether the account itself wrote the comment. Instagram may name it by
        # its Instagram-scoped id, which is not the account's id, so the names
        # are compared too: a name belongs to one account. Nil when Meta does not
        # say who wrote it.
        def own?(comment_account, comment)
          return true if comment.author_id == comment_account.external_id
          return if comment.author_name.blank?

          comment.author_name.casecmp?(own_name(comment_account).to_s)
        end

        # Every reply stands under a first-level comment, whoever it answers,
        # and Instagram's app begins an answer to a reply with that person's
        # name: "@name ...". The answered comment is then their last one there.
        def answered(parent, comment)
          name = comment.text.to_s[/\A@([\w.]+)/, 1]
          return parent unless parent && name

          siblings = Inclamo::Comment.received.where(platform: INSTAGRAM, parent_external_id: parent.external_id)
          siblings.where('lower(author_name) = ?', name.downcase).order(:written_at, :id).last || parent
        end

        # An ad that was not made from a post of the account.
        def ad_post?(comment, post)
          return post.media_type == AD if post&.media_type.present?

          comment.ad_id.present? && comment.original_post_id.blank?
        end

        private

        # `self_ig_scoped_id` is the account's own scoped id, sent when the
        # account comments on its own post.
        def comment_of(value, entry)
          from = value['from'].to_h
          media = value['media'].to_h
          own = from['self_ig_scoped_id'].present? && from['self_ig_scoped_id'].to_s == from['id'].to_s
          original = media['original_media_id'].to_s.presence
          Remote::Comment.new(
            external_id: (value['id'] || value['comment_id']).to_s, post_external_id: original || media['id'].to_s,
            parent_external_id: value['parent_id'].to_s.presence, author_id: own ? entry['id'].to_s : from['id'].to_s.presence,
            author_name: from['username'].presence, text: value['text'].presence, written_at: sent_at(entry['time']),
            ad_id: media['ad_id'].to_s.presence, original_post_id: original
          )
        end

        # With the ad's original post named, the type is the ad's, not the post's.
        def post_of(media)
          original = media['original_media_id'].to_s.presence
          Remote::Post.new(external_id: original || media['id'].to_s, media_type: (media['media_product_type'] unless original))
        end

        # Seconds, or milliseconds as in the events of messages.
        def sent_at(time)
          seconds = time.to_i
          seconds /= 1000 if seconds > 100_000_000_000
          seconds.positive? ? Time.zone.at(seconds) : Time.current
        end

        # The account's username, asked of Instagram once an hour. When Instagram
        # refuses it, the name the helpdesk knows the account by.
        def own_name(comment_account)
          key = "inclamo:comments:instagram_name:#{comment_account.external_id}"
          kept = ::Redis::Alfred.get(key)
          return kept if kept.present?

          name = comment_account.client.username
          ::Redis::Alfred.setex(key, name, NAME_KEPT) if name.present?
          name.presence || comment_account.name
        rescue Error::Refused
          comment_account.name
        end
      end
    end
  end
end
