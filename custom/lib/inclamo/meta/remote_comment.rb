# frozen_string_literal: true

module Inclamo
  module Meta
    # A comment as Meta showed it. `parent_id` is nil for one that stands under
    # the publication itself; the ids of authors are nil when Meta does not name
    # them. `named` is whom the text addresses: ids on Facebook, usernames in
    # lower case on Instagram. `hidden` is nil when Meta did not say.
    RemoteComment = Struct.new(:external_id, :publication_id, :parent_id, :parent_author_id, :author_id, :author_name, :text,
                               :attachment_type, :permalink, :written_at, :hidden, :named, keyword_init: true) do
      # From the fields of CommentReader::FACEBOOK; nil without an id or a date.
      def self.of_facebook(item, publication_id)
        parent = item['parent'].to_h
        author = item['from'].to_h
        dated(item['id'], item['created_time'],
              publication_id: publication_id, parent_id: parent['id'], parent_author_id: parent.dig('from', 'id'),
              author_id: author['id'], author_name: author['name'].presence, text: item['message'].presence,
              attachment_type: item.dig('attachment', 'type'), permalink: item['permalink_url'], hidden: item['is_hidden'],
              named: Array.wrap(item['message_tags']).pluck('id').compact)
      end

      # From the fields of CommentReader::INSTAGRAM; `parent` is the comment it
      # was found under.
      def self.of_instagram(item, publication_id, parent: nil)
        author = item['from'].to_h
        dated(item['id'], item['timestamp'],
              publication_id: publication_id, parent_id: item['parent_id'] || parent&.fetch('id'),
              parent_author_id: parent&.dig('from', 'id'), author_id: author['id'],
              author_name: author['username'].presence || item['username'].presence, text: item['text'].presence, hidden: item['hidden'],
              named: addressed(item['text']))
      end

      def self.dated(id, time, **facts)
        written_at = Time.zone.parse(time.to_s)&.utc
        new(external_id: id.to_s, written_at: written_at, **facts) if id.present? && written_at
      rescue ArgumentError
        nil
      end

      # Instagram's application begins an answer to a reply with the name of
      # whoever is answered: "@name ...".
      def self.addressed(text)
        text.to_s[/\A(?:\s*@[\w.]+)+/].to_s.scan(/@([\w.]+)/).map { |(name)| name.delete_suffix('.').downcase }
      end
      private_class_method :dated, :addressed

      def initialize(named: [], **facts)
        super(**facts, named: named)
      end

      # Whose thread it belongs to. While Meta does not say who wrote it, that
      # is the comment's own: a name alone never puts two people together.
      def author_key
        author_id || "#{CommentIntake::UNNAMED}#{external_id}"
      end
    end
  end
end
