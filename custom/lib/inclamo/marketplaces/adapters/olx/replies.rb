# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Olx
        # How a reply leaves for a chat of OLX.
        module Replies
          include Values

          # A message has to have a text, and files go along with it: they leave
          # with the last part of a long one.
          def plan(reply)
            texts = Text.split(reply.text.to_s, self.class.rules.text_limit)
            files = Array(reply.files)
            return texts.map { |text| text_unit(text) } if files.empty?
            raise Error::Refused.new('olx takes no file without a text', reason: :text_required) if texts.empty?

            *before, last = texts
            [*before.map { |text| text_unit(text) }, Unit.new(kind: :text_with_files, text: last, files: files)]
          end

          # OLX fetches the files itself, from the address of each.
          def deliver(thread, unit)
            body = { text: unit.text, attachments: Array(unit.files).map { |file| { url: file.url } }.presence }.compact
            answer = request(:post, "#{PARTNER}/threads/#{thread.external_id}/messages",
                             headers: headers.merge('content-type' => 'application/json'), body: body.to_json)
            Delivery.new(external_id: taken(answer, thread), state: :accepted, reason: nil)
          rescue Error::NotFound => e
            raise Error::ThreadClosed.new('olx has no such chat any more', http_status: e.http_status), cause: nil
          end

          private

          def text_unit(text)
            Unit.new(kind: :text, text: text, files: [])
          end

          # The message's name, if the answer holds one: OLX describes it as
          # "200" and no more. An error in it, or a page in its place, leaves open
          # what became of the message.
          def taken(answer, thread)
            said = said_by(answer)
            raise Error::InvalidResponse.new('olx answered 200 with an error', http_status: answer.status) if error_in(said)
            raise Error::InvalidResponse.new('olx answered 200 with a page', http_status: answer.status) if said.nil? && page?(answer)

            message = said['data'] if said.is_a?(Hash) && said['data'].is_a?(Hash)
            message ||= said
            name = message['uuid'].to_s if message.is_a?(Hash)
            name if name&.match?(Chats::NAME) && name != thread.external_id
          end

          def page?(answer)
            answer.headers['content-type'].to_s.include?('html') || answer.body.to_s.b.lstrip.start_with?('<')
          end
        end
      end
    end
  end
end
