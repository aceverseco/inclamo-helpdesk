# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # The posts of a connected account as the helpdesk keeps them
      # (Inclamo::CommentPost): the caption, the link and the preview are read
      # once, with the post's first comment, and again by the polls (Poll).
      module Posts
        module_function

        # What there is to say about the post: read from the platform when the
        # helpdesk does not have it yet, else what the caller was told. A post
        # that cannot be read is kept with what is known of it, since its comment
        # must be shown all the same.
        def details(comment_account, external_id, told, client)
          # Only the platform's own answer has the time of the publication.
          return told if told&.posted_at || comment_account.posts.where(external_id: external_id).where.not(posted_at: nil).exists?

          read(external_id, client) || told
        end

        # The post as the platform has it, or nil when it cannot be read.
        def read(external_id, client)
          client.post(external_id)
        rescue Error => e
          Receiving.log(:info, "post #{external_id} could not be read: #{e.class.name}")
          nil
        end

        # The post's row, made when there is none and brought up to date. One at
        # a time per account: two comments of a new post make one row.
        def save!(comment_account, external_id, details, ad: false, active_at: nil)
          comment_account.with_lock do
            post = comment_account.posts.find_or_initialize_by(external_id: external_id)
            post.assign_attributes(known(details).merge(account_id: comment_account.account_id))
            post.ad ||= ad
            post.active_at = [post.active_at, post.posted_at, active_at].compact.max
            post.save!
            post
          end
        end

        # What the platform left out does not erase what is there.
        def known(details)
          return {} unless details

          { caption: details.caption, media_type: details.media_type, permalink: details.permalink, preview_url: details.preview_url,
            posted_at: details.posted_at }.compact
        end
        private_class_method :known
      end
    end
  end
end
