# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # One run of the job: a notice for every website account without one, then
    # the app is told of the accounts it does not know as they are, those due
    # longest first, and the operator of what a person has to look at.
    class Run
      NOTICES = 100
      # No other account is begun after this long: an app that does not answer
      # must not keep the workers busy. The next run goes on.
      SECONDS = 45

      def call
        WebsiteAccountNotice.make_missing
        WebsiteAccountNotice.mark_waiting
        codes = WebsiteAccountNotices.missing_settings.empty? ? tell_of_due : []
        Alarms.new.call(codes)
      end

      private

      # The codes of what a person has to look at.
      def tell_of_due
        ids = WebsiteAccountNotice.free.due.to_tell.order(Arel.sql(WebsiteAccountNotice::NEXT_AT), :id).limit(NOTICES).pluck(:id)
        app_address = WebsiteAccountNotices.app_address
        ends = clock + SECONDS
        codes = []
        codes << tell(ids.shift, app_address) while ids.any? && clock < ends
        Rails.logger.info("[inclamo website accounts] #{ids.size} left to the next run") if ids.any?
        codes.compact.uniq
      end

      # One that fails is tried again an hour later, or, when that could not be
      # written down, once its hold has run out. The others are told all the same.
      def tell(notice_id, app_address)
        Telling.new(notice_id, app_address: app_address).call
      rescue StandardError => e
        Rails.logger.error("[inclamo website accounts] notice #{notice_id} failed: #{e.class} at #{e.backtrace&.first}")
        nil
      end

      def clock
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
