# frozen_string_literal: true

module Inclamo
  module Comments
    # A post and a comment as a platform describes them, in one shape for both
    # platforms: what Client answers, and what the webhooks are turned into.
    # A field the platform did not give is nil, never guessed: `hidden` and
    # `liked` are true, false or nil.
    module Remote
      Post = Struct.new(:external_id, :caption, :media_type, :permalink, :preview_url, :posted_at, :updated_at, :published, :comments_count,
                        keyword_init: true)

      # `parent_external_id` is nil at the first level. `ad_id` names the ad the
      # comment was written under, `original_post_id` the post that ad was made
      # from, when the platform says so.
      Comment = Struct.new(:external_id, :parent_external_id, :post_external_id, :author_id, :author_name, :text, :attachment_type, :written_at,
                           :hidden, :liked, :ad_id, :original_post_id, keyword_init: true)

      # One page of a list; `after` asks for the next one and is nil on the last.
      Page = Struct.new(:items, :after, keyword_init: true)

      # The comments of a post as far as they were read. `complete` is true only
      # when the platform showed the end of every list: a comment missing from
      # any other reading says nothing. `error` is what cut the reading short. A
      # reading of TikTok's may come in parts: `rest` is then what is left of it, and
      # `ids` names the comments of all parts so far (Tiktok::PostReading).
      Reading = Struct.new(:comments, :complete, :error, :rest, :ids, keyword_init: true)

      # A sent private message, by the platform's ids.
      PrivateMessage = Struct.new(:message_id, :recipient_id, keyword_init: true)

      module_function

      # Meta writes ISO 8601 in the Graph API and seconds in webhooks.
      def time(value)
        return if value.blank?

        value.is_a?(Integer) || value.to_s.match?(/\A\d+\z/) ? Time.zone.at(value.to_i) : Time.zone.parse(value.to_s)
      rescue ArgumentError
        nil
      end
    end
  end
end
