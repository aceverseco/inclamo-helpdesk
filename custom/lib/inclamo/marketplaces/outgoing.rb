# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # A reply of the helpdesk made fit for a platform before any part of it
    # leaves (capability marketplace-replies, "The platform's rules are checked
    # before anything leaves"). The whole of it is checked, its text and every
    # file, so that a refused file does not leave its text behind.
    #
    # A person's words are not changed: a reply that breaks a rule does not
    # leave, and NotSent names the fragment. A text of the AI agent, or one
    # nobody wrote for this buyer, is made plain and loses what the platform
    # does not allow; when nothing is left, it does not leave either.
    class Outgoing
      AI_SENDERS = %w[AgentBot Captain::Assistant].freeze
      # Enough of a file for its type to be known.
      FIRST_BYTES = 0...4.kilobytes

      # Values::Reply, or NotSent is raised.
      def self.prepare(message, adapter_class)
        new(message, adapter_class).prepare
      end

      # Whose text it is:
      #   :person     somebody of the team wrote it, here or in Slack, or sent
      #               it with a macro;
      #   :ai         a bot did: the AI agent;
      #   :automatic  nobody wrote it for this buyer: the greeting, the
      #               out-of-office text, the text at automatic resolution, an
      #               automation rule's.
      def self.author(message)
        return :automatic if message.template?
        return :ai if AI_SENDERS.include?(message.sender_type)

        message.sender_type == 'User' || message.external_source_id_slack.present? ? :person : :automatic
      end

      def initialize(message, adapter_class)
        @message = message
        @platform = adapter_class
        @rules = adapter_class.rules
      end

      def prepare
        # A form, a card or a survey: there is nothing on the platform to show it.
        refuse(:unsupported) unless @message.content_type.to_s == 'text'
        refuse(:automatic_text) if @message.template? && @rules.automatic_texts.empty?

        files = files_of_message
        text = text_of_message(files)
        check_files(files, text)
        Values::Reply.new(text: text, files: files)
      end

      private

      def refuse(code, **details)
        raise NotSent.new(code, platform: @platform.title, **details)
      end

      # --- the text -------------------------------------------------------

      def text_of_message(files)
        written = @message.content.to_s
        text = self.class.author(@message) == :person ? Text.as_written(written) : Text.plain(written, @rules)
        # Of a text with a file the file alone would say something else.
        refuse(:empty) if text.blank? && (files.empty? || written.present?)

        fragment = Text.fragment(text, @rules)
        refuse(:not_allowed, fragment: fragment) if fragment
        refuse(:too_long, limit: @rules.text_limit) if !@rules.split && Text.length(text) > @rules.text_limit
        text
      end

      # --- the files ------------------------------------------------------

      def files_of_message
        attachments = @message.attachments.sort_by(&:id)
        refuse(:files_not_taken) if attachments.any? && !@rules.takes_files?

        attachments.map { |attachment| file(attachment.file) }
      end

      def file(attached)
        refuse(:file_missing) unless attached.attached?

        blob = attached.blob
        Values::ReplyFile.new(name: blob.filename.to_s, content_type: type(blob), size: blob.byte_size,
                              url: -> { FileAddress.of(blob) }, opener: ->(&block) { blob.open(&block) })
      end

      # By its bytes: neither the name nor what the browser said of it tells what
      # the platform will find. What cannot be told by them is no type of a rule.
      def type(blob)
        first = blob.byte_size.positive? ? blob.service.download_chunk(blob.key, FIRST_BYTES) : ''
        Marcel::MimeType.for(StringIO.new(first))
      rescue ActiveStorage::FileNotFoundError
        refuse(:file_missing)
      end

      def check_files(files, text)
        return if files.empty?

        limit = @rules.files_per_reply
        refuse(:too_many_files, limit: limit) if limit && files.size > limit
        refuse(:text_required) if text.blank? && @rules.files_need_text
        files.each { |file| check_file(file) }
      end

      def check_file(file)
        limits = { name: file.name, types: @rules.file_types, size: @rules.file_size }
        refuse(:file_type, **limits) if @rules.file_types.exclude?(file.content_type)
        refuse(:file_too_large, **limits) if file.size > @rules.file_size
      end
    end
  end
end
