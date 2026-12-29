# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # How a message of a marketplace looks here: whose it is, and what stands
      # for what cannot be shown. Only the side the shop talks to writes
      # incoming messages: the buyer, or the platform's operator or support
      # where the dialogs are with them. All that is nobody's word is a line
      # between the messages.
      class Form
        MAX = 150_000 # characters Chatwoot takes in one message
        MAX_NAME = 255

        # `counterpart` is the adapter's.
        def initialize(words, counterpart)
          @words = words
          @counterpart = counterpart
        end

        # :incoming, :outgoing or :activity.
        def type(entry)
          case entry.author
          when :buyer then :incoming
          when :shop, :automatic then :outgoing
          when :platform then @counterpart == :buyer ? :activity : :incoming
          else :activity
          end.then { |type| empty?(entry) ? :activity : type }
        end

        # The attributes of the message but for its place, time and sender.
        # `files` is [[file, its copy or nil]]; `past`: of the dialog's past.
        def attributes(entry, files, past: false)
          type = type(entry)
          { message_type: type, content: content(entry, files, past), source_id: entry.external_id,
            status: type == :outgoing ? :delivered : :sent, content_attributes: marks(entry) }
        end

        # The attributes of the line for a message that is passed over.
        def passed_over(entry)
          { message_type: :activity, content: @words.passed_over, source_id: entry.external_id }
        end

        private

        def empty?(entry)
          entry.unreadable || (entry.files.blank? && said(entry.message).nil?)
        end

        def content(entry, files, past)
          return @words.passed_over if entry.unreadable
          return @words.unknown if empty?(entry)

          lines = files.filter_map { |file, copy| line(file, past) unless copy }.join("\n")
          [said(entry.message)&.first(MAX - lines.size - 1), lines.presence].compact.join("\n").presence
        end

        # The database takes no NUL in a text.
        def said(message)
          message.text.to_s.scrub.delete("\u0000").presence || (@words.label(message.label) if message.label)
        end

        def line(file, past)
          name = file.name.to_s.scrub.delete("\u0000").squish.first(MAX_NAME)
          past ? @words.past_file(name) : @words.file_missing(name)
        end

        # The shop's own words, written outside the helpdesk, count as a
        # person's answer; the page shows where they were written.
        def marks(entry)
          marks = entry.from_shop? ? { 'external_echo' => true, 'inclamo_written_on' => @words.platform } : {}
          author = author(entry.message)
          author ? marks.merge('inclamo_author' => author) : marks
        end

        # Many people of the platform's write to a shop, and all of them are one
        # contact: the page names each over his message. With a buyer on the other
        # side the contact has the name.
        def author(message)
          return if @counterpart == :buyer || message.unreadable

          name = message.author_name.to_s.scrub.delete("\u0000").squish.first(MAX_NAME).presence
          { 'id' => message.author_id&.to_s, 'name' => name }.compact.presence
        end
      end
    end
  end
end
