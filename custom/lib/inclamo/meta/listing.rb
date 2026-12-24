# frozen_string_literal: true

module Inclamo
  module Meta
    # One of the lists Meta keeps of a source's publications. A Page has two,
    # its posts and its Reels, and Meta does not say whether a Reel is in the
    # first as well: Merge shows it once.
    #
    # The fields of a Page's posts are exactly these: with a summary of the
    # comments or reactions Meta refuses the whole request to a connection
    # that may not read what other people write.
    class Listing
      EDGES = {
        'posts' => %w[published_posts id,message,created_time,permalink_url,full_picture],
        'reels' => %w[video_reels id,post_id,description,picture,created_time,permalink_url,published],
        'media' => %w[media id,caption,media_type,media_product_type,media_url,thumbnail_url,permalink,timestamp,username]
      }.freeze
      KINDS = { 'facebook' => %w[posts reels], 'instagram' => %w[media] }.freeze
      # What Instagram lists beside its posts and Reels.
      NOT_PUBLICATIONS = %w[STORY AD].freeze
      FACEBOOK = 'https://www.facebook.com'
      REEL_ADDRESS = %r{/reel/([^/?#]+)}
      META_HOST = /(?:\A|\.)(?:facebook|instagram)\.com\z/i

      attr_reader :source, :kind

      def self.of(source)
        KINDS.fetch(source.network).map { |kind| new(source, kind) }
      end

      def initialize(source, kind)
        @source = source
        @kind = kind
      end

      def key
        "#{source.id}/#{kind}"
      end

      def path
        "#{URI.encode_www_form_component(source.external_id)}/#{EDGES.fetch(kind).first}"
      end

      def fields
        EDGES.fetch(kind).last
      end

      # The publications among Meta's items. One without an id or a date has
      # no place in a list by date.
      def publications(items)
        items.filter_map do |item|
          publication = send(kind, item)
          publication if publication && publication.listed_id.present? && publication.published_at
        end
      end

      private

      def posts(item)
        permalink = web_address(item['permalink_url'])
        video_id = permalink.to_s[REEL_ADDRESS, 1]
        build(item, id: item['id'], video_id: video_id, type: video_id ? 'reel' : 'post', caption: item['message'],
                    permalink: permalink, preview_url: item['full_picture'], published_at: item['created_time'])
      end

      def reels(item)
        return if item['published'] == false

        build(item, id: post_id(item['post_id']), video_id: item['id'], type: 'reel', caption: item['description'],
                    permalink: web_address(item['permalink_url']), preview_url: item['picture'], published_at: item['created_time'])
      end

      def media(item)
        return if NOT_PUBLICATIONS.include?(item['media_product_type'])

        preview = item['media_type'] == 'VIDEO' ? item['thumbnail_url'] : item['media_url']
        build(item, id: item['id'], type: item['media_product_type'] == 'REELS' ? 'reel' : 'post', caption: item['caption'],
                    permalink: web_address(item['permalink']), preview_url: preview, published_at: item['timestamp'])
      end

      def build(item, id:, type:, caption:, permalink:, preview_url:, published_at:, video_id: nil)
        Publication.new(
          source: source, id: id&.to_s, video_id: video_id&.to_s, listed_id: item['id'].to_s, type: type, caption: caption.presence,
          account_name: item['username'].presence || source.name, permalink: permalink,
          preview_url: (preview_url if preview_url.to_s.match?(%r{\Ahttps?://}i)), published_at: time(published_at)
        )
      end

      # A Reel names its post without the Page's part, which the posts'
      # listing and the comments' notifications both have.
      def post_id(value)
        return if value.blank?

        value.to_s.include?('_') ? value.to_s : "#{source.external_id}_#{value}"
      end

      # Meta gives some addresses as a path. One that does not lead to Meta is
      # not shown.
      def web_address(value)
        text = value.to_s
        text = "#{FACEBOOK}#{text}" if source.network == 'facebook' && text.start_with?('/')
        uri = URI.parse(text)
        text if uri.is_a?(URI::HTTPS) && uri.host.to_s.match?(META_HOST)
      rescue URI::InvalidURIError
        nil
      end

      # Meta writes a time as ISO 8601 or, in some listings, in seconds.
      def time(value)
        value.to_s.match?(/\A\d+\z/) ? Time.at(value.to_i).utc : Time.zone.parse(value.to_s)&.utc
      rescue ArgumentError
        nil
      end
    end
  end
end
