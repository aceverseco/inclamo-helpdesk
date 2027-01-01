# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Prom
        # One entry of Prom's history of messages, read into our form. Prom
        # knows five types: `message` and `attachment` are somebody's words and
        # files; `context` is the card of the order or product the dialog is
        # about, and nobody's message; `notification` and `system` are notices of
        # Prom's own, of which the documents say no more than the names. Never the
        # buyer's words: `is_sender` is false for them too. A type not known yet
        # becomes a line that something can be seen on Prom.
        #
        # An entry that lacks what tells whose it is, when it was written or
        # which it is comes out as `unreadable`, so that it costs itself and not
        # the ones around it.
        class Entry
          include Values

          UNKNOWN = 'inclamo.marketplaces.messages.unknown'
          SERVICE = 'inclamo.marketplaces.messages.service'
          WORDS = %w[message attachment].freeze
          NOTICES = %w[notification system].freeze
          CONTEXT = 'context'
          SUBJECTS = %w[order product].freeze
          # The longest number or name of Prom's that is kept as it is; two of
          # them and a time make a marker (Prom#summary).
          LONGEST = 100
          # The longest name of a dialog.
          MAX_NAME = 255
          # The address integrators use; Prom's documents do not name one, and
          # none for a product.
          ORDER_URL = 'https://my.prom.ua/cms/order/edit/%s'

          attr_reader :room, :sent_at, :written_at

          # Prom's times are in UTC and do not say so.
          def self.time(value)
            ActiveSupport::TimeZone['UTC'].iso8601(value) if value.is_a?(String)
          rescue ArgumentError
            nil
          end

          # `later` is the time of the entry after it in the answer: where a
          # time cannot be read, the entry keeps its place.
          def initialize(row, later)
            @row = row
            @room = text_of('room_ident')
            @sent_at = self.class.time(row['date_sent'])
            @written_at = sent_at || later
          end

          # One made of the rest where there is none, or of itself where it is too
          # long. Whether it was read there is no part of it: that changes.
          def id
            @id ||= own_id && own_id.size <= LONGEST ? own_id : "?#{Digest::SHA256.hexdigest(own_id || @row.except('status').to_json).first(32)}"
          end

          # Of two in one second the one with the smaller number is the earlier.
          def order
            [written_at, number? ? @row['id'] : 0]
          end

          # When its text was changed; nil for one nobody has changed.
          def edited_at
            changed_at = self.class.time(@row['date_edited'])
            changed_at if changed_at && sent_at && changed_at > sent_at
          end

          def buyers?
            !unreadable? && WORDS.include?(@row['type']) && @row['is_sender'] == false
          end

          def buyer_name
            text_of('user_name')&.first(255)
          end

          def buyer_phone
            text_of('user_phone')
          end

          def subject
            type = @row['context_item_type']
            number = @row['context_item_id'].to_s
            return unless SUBJECTS.include?(type) && number.match?(/\A\d{1,#{LONGEST}}\z/o)

            Subject.new(type: type, id: number, title: nil, url: (format(ORDER_URL, number) if type == 'order'))
          end

          # Whether it is a message of its own; the card of a dialog's subject is not.
          def message?
            unreadable? || @row['type'] != CONTEXT || subject.nil? || words.present?
          end

          # `about` is the subject of a card that came right before it.
          def message(about = nil)
            RemoteMessage.new(external_id: id, author: author, text: (words unless unreadable?), label: label, files: unreadable? ? [] : files,
                              written_at: written_at, edited_at: edited_at, delivery: nil, reason: nil, subject: subject || about,
                              unreadable: unreadable?)
          end

          private

          def number?
            @row['id'].is_a?(Integer)
          end

          def own_id
            number? ? @row['id'].to_s : text_of('id')
          end

          def unreadable?
            return @unreadable if defined?(@unreadable)

            @unreadable = sent_at.nil? || own_id.nil? || !@row['type'].is_a?(String) || !form? || nobodys?
          end

          # Words that do not say whose they are.
          def nobodys?
            WORDS.include?(@row['type']) && [true, false].exclude?(@row['is_sender'])
          end

          def form?
            body, attachments = @row.values_at('body', 'attachments')
            (body.nil? || body.is_a?(String)) && (attachments.nil? || attachments.is_a?(Array))
          end

          def author
            return :system if unreadable?
            return :platform if notice?
            return :system if label || WORDS.exclude?(@row['type'])

            @row['is_sender'] ? :shop : :buyer
          end

          def notice?
            NOTICES.include?(@row['type'])
          end

          def label
            return if unreadable?
            return (SERVICE if words.nil?) if notice?
            return if WORDS.include?(@row['type']) ? words.present? || files.any? : @row['type'] == CONTEXT && words.present?

            UNKNOWN
          end

          # As it was written, with its line breaks.
          def words
            clean(@row['body']).presence if @row['body'].is_a?(String)
          end

          def files
            Array(@row['attachments']).grep(Hash).map do |file|
              size = file['attachment_size']
              RemoteFile.new(name: said(file['attachment_name']) || said(file['attachment_uid']) || 'file',
                             content_type: said(file['attachment_mime_type']), size: (size if size.is_a?(Integer)),
                             ref: said(file['attachment_url']))
            end
          end

          def text_of(field)
            said(@row[field])
          end

          def said(value)
            clean(value).strip.presence if value.is_a?(String)
          end

          # The database takes no NUL in a text.
          def clean(value)
            value.delete("\u0000")
          end
        end
      end
    end
  end
end
