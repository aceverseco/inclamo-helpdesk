# frozen_string_literal: true

module Inclamo
  module Meta
    # One published post or Reel of a source. `id` is the id Meta reports its
    # comments by; nil for a Reel whose post id Meta has not given yet, to
    # which nothing can be bound. A Page's Reel has another id as a video
    # (`video_id`). `listed_id` is whichever of them its listing names it by.
    Publication = Struct.new(:source, :id, :video_id, :listed_id, :type, :caption, :account_name, :permalink, :preview_url, :published_at,
                             keyword_init: true) do
      def bindable?
        !id.nil?
      end

      # The place in a listing: the greater, the newer.
      def place
        [published_at.to_i, listed_id]
      end

      def shown_id
        id || listed_id
      end

      def key
        [source.network, source.external_id, shown_id]
      end

      # Every key it may go by: two records that share one are the same Reel,
      # listed among the posts and among the Reels.
      def names
        [id, video_id].compact.map { |one| [source.network, source.external_id, one] }
      end

      # One publication of two such records, at the place of this one. The
      # Reel's own record says more; the post's has the id for sure and the
      # picture in full size, where the Reel's is 160 pixels wide. Of the two
      # dates this one is the later, the one it came out on: a video may have
      # been uploaded long before.
      def joined_with(twin)
        reel, post = listed_id == video_id ? [self, twin] : [twin, self]
        reel.dup.tap do |one|
          one.id ||= post.id
          one.preview_url = post.preview_url || reel.preview_url
          one.published_at = published_at
        end
      end
    end
  end
end
