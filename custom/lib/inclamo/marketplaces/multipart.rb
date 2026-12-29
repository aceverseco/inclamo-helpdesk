# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # The body of a call that carries files: multipart/form-data (RFC 7578),
    # built in memory, because Http counts one time limit for the whole call.
    #
    # A file of a reply answers `name`, `content_type`, `size` and `open`, which
    # yields its content as an IO; ActiveStorage::Blob#open does the last.
    class Multipart
      def initialize
        @boundary = "inclamo-#{SecureRandom.hex(16)}"
        @body = ''.b
      end

      def content_type
        "multipart/form-data; boundary=#{@boundary}"
      end

      # A part that is no file, in the content type the platform asks for.
      def field(name, type, content)
        part("name=\"#{name}\"", type, content)
      end

      # The name goes as it is but for what would end it. The file is read here,
      # before the call begins: whatever our storage has against it, nothing left.
      def file(field, file)
        name = file.name.to_s.scrub.gsub(/["\\[:cntrl:]]/, '_').presence || 'file'
        part("name=\"#{field}\"; filename=\"#{name}\"", file.content_type, content_of(file))
      end

      def to_s
        @body + "--#{@boundary}--\r\n".b
      end

      # Never prints what somebody wrote.
      def inspect
        "#<#{self.class.name} #{@body.bytesize} bytes>"
      end

      private

      # The words of these errors may name the file.
      def content_of(file)
        file.open(&:read)
      rescue StandardError
        raise Error::Refused.new('a file of the reply could not be read', reason: :file_missing), cause: nil
      end

      def part(disposition, type, content)
        @body << "--#{@boundary}\r\nContent-Disposition: form-data; #{disposition}\r\nContent-Type: #{type}\r\n\r\n".b << content.b << "\r\n".b
        self
      end
    end
  end
end
