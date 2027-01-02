# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Monomarket
        # One message of a request, read into our form. MERCHANT is the shop,
        # through the API or in the cabinet; SUPPORT is monomarket. A side that
        # is not known yet is nobody's here: its words are shown between the
        # messages, and nobody answers them as the support's.
        #
        # A message that lacks what tells which it is or whose comes out as
        # `unreadable`, so that it costs itself and not the ones around it. So does
        # one of which only the request's own short word is known (`brief`): filed
        # from that, it would stay without its files. But whose it is that word
        # tells, and a reply may depend on it. The engine asks again for either
        # before it passes it over.
        class Entry
          include Values

          AUTHORS = { 'SUPPORT' => :platform, 'MERCHANT' => :shop }.freeze

          def initialize(row, brief: false)
            @row = row
            @brief = brief
          end

          # One made of the rest where there is none. The addresses of files are
          # no part of it: they may change.
          def id
            own_id || "?#{Digest::SHA256.hexdigest(@row.values_at('sender', 'text', 'createdAt').to_json).first(32)}"
          end

          # When it was written, or nil: monomarket may not tell.
          def sent_at
            Monomarket.time_of(@row['createdAt'])
          end

          def message(written_at)
            RemoteMessage.new(external_id: id, author: author, author_name: Monomarket.said(@row['authorName'])&.first(255),
                              text: (words unless unreadable?), label: nil, files: unreadable? ? [] : files, written_at: written_at,
                              edited_at: nil, delivery: nil, reason: nil, subject: nil, unreadable: unreadable?, undated: sent_at.nil?)
          end

          private

          def own_id
            Monomarket.said(@row['id'])
          end

          def author
            unreadable? && !@brief ? :system : AUTHORS.fetch(@row['sender'], :system)
          end

          def unreadable?
            text, attachments = @row.values_at('text', 'attachments')
            @brief || own_id.nil? || Monomarket.said(@row['sender']).nil? || !(text.nil? || text.is_a?(String)) ||
              !(attachments.nil? || attachments.is_a?(Array))
          end

          # As it was written, with its line breaks. The database takes no NUL.
          def words
            @row['text'].to_s.delete("\u0000").presence
          end

          # A name and a type are known only of a file that came through the API.
          # The type is then read from the content by whoever keeps the file. An
          # address may hold a name as it was typed, which no request can carry.
          def files
            Array(@row['attachments']).grep(Hash).map do |file|
              name, type, address = file.values_at('filename', 'contentType', 'url').map { |value| Monomarket.said(value) }
              address = address&.gsub(/[^\x21-\x7E]/) { |letter| URI.encode_uri_component(letter) }
              RemoteFile.new(name: name || name_in(address) || 'file', content_type: type, size: nil, ref: address)
            end
          end

          def name_in(address)
            Monomarket.said(URI.decode_uri_component(File.basename(URI.parse(address).path.to_s)).scrub.delete('/')) if address
          rescue URI::InvalidURIError, ArgumentError
            nil
          end
        end
      end
    end
  end
end
