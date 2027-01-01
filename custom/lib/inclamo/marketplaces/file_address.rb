# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # An address for one file of a reply, for a platform that does not take the
    # file itself and fetches it (OLX). It opens without a sign-in, leads to that
    # file only, and ends after a day. The helpdesk serves the file from there
    # itself, so it is the same with files on a disk and in a closed bucket, and
    # the platform has no redirect to follow. Chatwoot's own address of a file
    # never ends, so it is not given away.
    #
    # Whoever has the address has the file: make it when the reply leaves, and
    # keep it out of logs, of errors and of the database.
    module FileAddress
      LIFE = 24.hours

      # `file` is an attached file or its blob.
      def self.of(file)
        Rails.application.routes.url_helpers.rails_storage_proxy_url(file, expires_in: LIFE)
      end
    end
  end
end
