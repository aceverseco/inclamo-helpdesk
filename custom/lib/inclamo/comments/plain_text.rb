# frozen_string_literal: true

module Inclamo
  module Comments
    # A text as the public reads it under a post (capability social-comments):
    # without markdown, a link as its address. A person's reply becomes this as it
    # is published (ReplyService); what the AI agent writes, and a draft a person
    # edited, before it is checked, kept and given its marker, so that the text
    # checked is the text published.
    module PlainText
      # The renderer's channel whose messages hold text only.
      CHANNEL = 'Channel::Sms'
      # What that renderer leaves or writes twice: a crossed-out word's marks, and
      # a link whose words are its address.
      LEFT = [[/~~(?=\S)(.+?)(?<=\S)~~/, '\1'], [%r{<(https?://[^>\s]+)>}, '\1'], [%r{\[(https?://[^\]\s]+)\]\(\1\)}, '\1']].freeze

      module_function

      def of(text)
        content = LEFT.reduce(text.to_s) { |plain, (marked, words)| plain.gsub(marked, words) }
        ::Messages::MarkdownRendererService.new(content, CHANNEL).render.to_s.strip
      end
    end
  end
end
