# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # What a platform takes in a reply; data of its adapter. Outgoing checks a
    # whole reply against it before any part leaves.
    #   text_limit       characters in one message, counted as Text.length does;
    #   split            whether a longer text leaves in parts; where it does
    #                    not, a longer one does not leave at all;
    #   links, contacts  whether they are allowed;
    #   forbidden        signs the platform refuses, of one character or more:
    #                    where one is a part of another, the longer comes first;
    #   replacements     what the AI agent's text gets in their place, looked for
    #                    in the same order and once: { sign => words };
    #   file_types       content types, empty where no file can be sent;
    #   no_files         what NotSent then says: that the platform takes none,
    #                    :text_only, that it takes nothing but text, or
    #                    :files_not_built, that they do not leave from here yet;
    #   file_size        bytes of one file;
    #   files_per_reply  nil where the platform names no number;
    #   files_need_text  whether a file leaves only along with a text;
    #   automatic_texts  which of AUTOMATIC_TEXTS may leave.
    Rules = Data.define(:text_limit, :split, :links, :contacts, :forbidden, :replacements, :file_types, :no_files, :file_size, :files_per_reply,
                        :files_need_text, :automatic_texts) do
      def initialize(no_files: :files_not_taken, files_need_text: false, **) = super

      def allows_automatic?(text)
        automatic_texts.include?(text)
      end

      def takes_files?
        file_types.present? && files_per_reply != 0
      end

      # What the AI agent is told, to write within it.
      def for_ai
        { text_limit: text_limit, links: links, contacts: contacts, forbidden: forbidden }
      end
    end

    # The account's greeting, its out-of-office text and its text at automatic
    # resolution.
    Rules::AUTOMATIC_TEXTS = %i[greeting out_of_office auto_resolve].freeze
  end
end
