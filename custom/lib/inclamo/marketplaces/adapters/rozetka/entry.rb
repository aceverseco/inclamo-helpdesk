# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # One message of a chat, read into our form.
        class Entry
          include Values

          UNKNOWN = 'inclamo.marketplaces.messages.unknown'
          # `sender`: Rozetka's lines to the seller and to the buyer, the shop's
          # manager, the buyer. The first two are said not to be given at all.
          AUTHORS = { 0 => :platform, 1 => :platform, 2 => :shop, 3 => :buyer }.freeze

          # Its number at Rozetka, or nil; Chat takes away one that is another's.
          attr_accessor :number
          # Which of several messages that are the same in everything this one is.
          attr_writer :nth

          # `changed_at` is the time of the chat's last message, for one whose own
          # time cannot be read: never too early, so it is not taken for the past.
          def initialize(row, chat_id, changed_at)
            @row = row.slice('body', 'created', 'sender', 'status', 'files')
            @number = Raw.number(row['id'])
            @chat_id = chat_id
            @changed_at = changed_at
            @nth = 1
          end

          # The field tables have a number of the message, and no example shows
          # one. Without it a name is made of what does not change afterwards: not
          # of the moderation, and not of whether the message was read.
          def id
            number || "?#{Digest::SHA256.hexdigest([*traits, @nth].to_json).first(32)}"
          end

          def traits
            @traits ||= [@chat_id, *@row.values_at('sender', 'created', 'body').map { |value| Raw.text(value) },
                         files.map { |file| [file.ref, file.name, file.size] }]
          end

          def timed?
            !sent_at.nil?
          end

          def written_at
            sent_at || @changed_at
          end

          def remote
            verdict = Moderation.of(@row['status']) if author == :shop
            RemoteMessage.new(external_id: id, author: author, text: text, label: label, files: files, written_at: written_at, edited_at: nil,
                              delivery: verdict&.state, reason: verdict&.reason, subject: nil)
          end

          def inspect
            "#<#{self.class.name} id=#{id.inspect}>"
          end

          private

          def sent_at
            @sent_at ||= Clock.time(@row['created'])
          end

          # Words of nobody we know are shown as a line, and never as the buyer's.
          def author
            AUTHORS.fetch(Integer(@row['sender'].to_s, 10, exception: false), :system)
          end

          def label
            UNKNOWN if author == :system || (text.nil? && files.empty?)
          end

          # As it was written, with its line breaks.
          def text
            Raw.text(@row['body'])
          end

          def files
            @files ||= Raw.rows(@row['files']).to_a.map do |file|
              name = Raw.text(file['name'])&.strip.presence || 'file'
              size = file['size'] if file['size'].is_a?(Integer)
              RemoteFile.new(name: name, content_type: type_of(name), size: size, ref: Raw.number(file['id']))
            end
          end

          # Rozetka tells only a picture, a table, a document or a PDF.
          def type_of(name)
            type = Marcel::MimeType.for(name: name)
            type unless type == Marcel::MimeType::BINARY
          end
        end
      end
    end
  end
end
