# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # What a platform takes in a reply; data of its adapter.
    #   text_limit       characters in one message;
    #   split            whether a longer text leaves in parts;
    #   links, contacts  whether they are allowed;
    #   forbidden        characters the platform refuses;
    #   replacements     what the AI agent's text gets in their place;
    #   file_types       content types, empty where no file can be sent;
    #   file_size        bytes of one file;
    #   files_per_reply  nil where the platform names no number;
    #   automatic_texts  which of AUTOMATIC_TEXTS may leave.
    Rules = Data.define(:text_limit, :split, :links, :contacts, :forbidden, :replacements, :file_types, :file_size, :files_per_reply,
                        :automatic_texts) do
      def allows_automatic?(text)
        automatic_texts.include?(text)
      end
    end

    # The account's greeting, its out-of-office text and its text at automatic
    # resolution.
    Rules::AUTOMATIC_TEXTS = %i[greeting out_of_office auto_resolve].freeze
  end
end
