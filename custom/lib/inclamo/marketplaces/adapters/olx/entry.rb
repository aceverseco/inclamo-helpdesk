# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Olx
        # One message of a chat on OLX, read into our form. `received` is the
        # other person's and `sent` the seller's, in the OLX app or through us.
        # OLX says that new types may appear: one of those becomes a line that
        # something can be seen on OLX, never the buyer's words.
        #
        # A message that lacks what tells whose it is, when it was written or
        # which it is comes out as `unreadable`, so that it costs itself and not
        # the ones around it. OLX may show a phone beside a message; it is not
        # taken.
        class Entry
          include Values

          UNKNOWN = 'inclamo.marketplaces.messages.unknown'
          SIDES = { 'received' => :buyer, 'sent' => :shop }.freeze
          TIME = /\A(\d{4}-\d\d-\d\d)[ T](\d\d:\d\d(?::\d\d(?:\.\d+)?)?)\s*(\S*)\z/

          # When OLX says it was written, or nil where that cannot be read.
          attr_reader :sent_at
          # The same, or for one without it the time of a neighbour.
          attr_accessor :written_at

          def initialize(row, time_zone)
            @row = row
            @sent_at = @written_at = time_of(row['created_at'], time_zone)
          end

          # In the hour that comes twice, when the clocks go back, OLX's time
          # stands for two moments. The later one it is, unless that is after
          # `limit`: the message that follows, or now. Taken for an hour old, a new
          # message would be put above those before it, or not be looked for at all.
          # Answers its time, the limit of the one before.
          def settle!(limit)
            @sent_at = @written_at = sent_at + 1.hour if @twice && sent_at + 1.hour <= limit
            @twice = false
            sent_at || limit
          end

          # The uuid; OLX gives its old numbers up. Where there is none, one is
          # made of what does not change when the message is read there.
          def id
            uuid || "?#{Digest::SHA256.hexdigest(@row.slice('id', 'created_at', 'type', 'text').to_json).first(32)}"
          end

          # Whether it was written after `other`, as far as OLX tells. Where their
          # times do not, being one or of the hour that comes twice, its old numbers
          # do: they are counted up.
          def after?(other)
            order = sent_at <=> other.sent_at
            order = number <=> other.number if order.zero? || (@twice && other.twice)
            order.positive?
          end

          def shops?
            @row['type'] == 'sent'
          end

          # The other person's, and not read by the seller.
          def unread?
            @row['type'] == 'received' && @row['is_read'] == false
          end

          # `about` is the Subject of the chat, or nil.
          def message(about)
            readable = !unreadable?
            RemoteMessage.new(external_id: id, author: readable ? SIDES.fetch(@row['type'], :system) : :system, text: (words if readable),
                              label: (UNKNOWN if readable && !plain?), files: readable ? files : [], written_at: written_at, edited_at: nil,
                              delivery: nil, reason: nil, subject: about, unreadable: !readable)
          end

          # Never prints what somebody wrote.
          def inspect
            "#<#{self.class.name} id=#{id.inspect} written_at=#{written_at.inspect}>"
          end

          protected

          attr_reader :twice

          def number
            @row['id'].is_a?(Integer) ? @row['id'] : 0
          end

          private

          def uuid
            said(@row['uuid'])
          end

          def unreadable?
            sent_at.nil? || uuid.nil? || !@row['type'].is_a?(String) || !form?
          end

          def form?
            (@row['text'].nil? || @row['text'].is_a?(String)) && [@row['attachments'], @row['cvs']].all? { |list| list.nil? || list.is_a?(Array) }
          end

          # Whether it shows by itself what it is.
          def plain?
            SIDES.key?(@row['type']) && (words.present? || files.any?)
          end

          # As it was written, with its line breaks.
          def words
            clean(@row['text']).presence if @row['text'].is_a?(String)
          end

          # Pictures, and the CVs of a job advert. OLX tells neither the type nor
          # the size.
          def files
            [*@row['attachments'], *@row['cvs']].grep(Hash).map do |file|
              RemoteFile.new(name: said(file['name']) || 'file', content_type: nil, size: nil, ref: said(file['url']))
            end
          end

          def said(value)
            clean(value).strip.presence if value.is_a?(String)
          end

          # The database takes no NUL in a text.
          def clean(value)
            value.delete("\u0000")
          end

          # OLX's times name no zone. Should one do, it counts.
          def time_of(value, time_zone)
            day, time, zone = TIME.match(value)&.captures if value.is_a?(String)
            return unless day

            time_zone.iso8601("#{day}T#{time}#{zone}").tap do |read|
              @twice = zone.empty? && (read + 1.hour).strftime('%F %T') == read.strftime('%F %T')
            end
          rescue ArgumentError
            nil
          end
        end
      end
    end
  end
end
