# frozen_string_literal: true

module Inclamo
  module Meta
    # Whether comments of a source can be received and answered with the access
    # its Page has now. The two are apart: comments may well come in where no
    # reply can be sent. `private_messages` says whether the same access still
    # does for those. The three are nil when Meta did not say.
    CommentAccess = Struct.new(:status, :missing, :receive, :answer, :private_messages, keyword_init: true) do
      def self.of(source, grants)
        return new(status: grants.status, missing: []) unless grants.known?
        return new(status: Error::RECONNECT, missing: [], receive: false, answer: false, private_messages: false) if ended?(source, grants)

        receive, answer, messages = [Comments::RECEIVE, Comments::ANSWER, Comments::PRIVATE_MESSAGES].map do |needed|
          lacking(needed.fetch(source.network), source, grants)
        end
        missing = receive | answer
        new(status: missing.empty? ? Grants::OK : Error::PERMISSION, missing: missing, receive: receive.empty?, answer: answer.empty?,
            private_messages: messages.empty?)
      end

      # Whether only a new login helps.
      def self.ended?(source, grants)
        grants.dead? || (source.network == 'instagram' && grants.instagram_ended?)
      end

      def self.lacking(permissions, source, grants)
        page = source.inbox.channel
        permissions.reject { |permission| grants.holds?(permission, [page.page_id, page.instagram_id].compact) }
      end
      private_class_method :ended?, :lacking
    end
  end
end
