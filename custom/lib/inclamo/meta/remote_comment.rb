# frozen_string_literal: true

module Inclamo
  module Meta
    # A comment as Meta showed it. `parent_id` is nil for one that stands under
    # the publication itself; the ids of authors are nil when Meta does not name
    # them. `named` is whom the text addresses: ids on Facebook, usernames in
    # lower case on Instagram. `tagged` is where the text has the names of people
    # without a sign before them, as Facebook writes them: [[from, length], ...]
    # in characters. `hidden` is nil when Meta did not say.
    RemoteComment = Struct.new(:external_id, :publication_id, :parent_id, :parent_author_id, :author_id, :author_name, :text,
                               :attachment_type, :permalink, :written_at, :hidden, :named, :tagged, keyword_init: true) do
      # From the fields of CommentReader::FACEBOOK; nil without an id or a date.
      def self.of_facebook(item, publication_id)
        parent = item['parent'].to_h
        author = item['from'].to_h
        tags = Array.wrap(item['message_tags'])
        dated(item['id'], item['created_time'],
              publication_id: publication_id, parent_id: parent['id'], parent_author_id: parent.dig('from', 'id'),
              author_id: author['id'], author_name: author['name'].presence, text: item['message'].presence,
              attachment_type: item.dig('attachment', 'type'), permalink: item['permalink_url'], hidden: item['is_hidden'],
              named: tags.pluck('id').compact, tagged: tags.filter_map { |tag| place_of(tag, item['message'].to_s) }.uniq)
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

      # Meta says where the name stands. Whether it counts a picture sign as one
      # character or two is not known, and whoever writes may have left a part of
      # the name only: what stands there has to be of the name, or it is looked
      # for.
      def self.place_of(tag, text)
        name, from, length = tag.values_at('name', 'offset', 'length')
        parts = name.to_s.split
        there = text[from, length] if from && length
        return [from, length] if there.present? && there == there.strip && (there.split - parts).empty?

        found = [name.to_s, *parts].select { |part| part.length > 1 }.find { |part| text.include?(part) }
        return [text.index(found), found.length] if found

        [from, there.length] if there.present?
      end

      # Instagram's application begins an answer to a reply with the name of
      # whoever is answered: "@name ...".
      def self.addressed(text)
        text.to_s[/\A(?:\s*@[\w.]+)+/].to_s.scan(/@([\w.]+)/).map { |(name)| name.delete_suffix('.').downcase }
      end
      private_class_method :dated, :place_of, :addressed

      def initialize(named: [], tagged: [], **facts)
        super(**facts, named: named, tagged: tagged)
      end

      # Whose thread it belongs to. While Meta does not say who wrote it, that
      # is the comment's own: a name alone never puts two people together.
      def author_key
        author_id || "#{CommentIntake::UNNAMED}#{external_id}"
      end
    end
  end
end
