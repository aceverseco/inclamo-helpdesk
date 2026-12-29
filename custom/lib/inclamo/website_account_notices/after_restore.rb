# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # The operator's command after the database came back from a backup
    # (custom/lib/tasks/inclamo_website_accounts.rake). The helpdesk then takes
    # for confirmed what the app may have been told otherwise since, so the app
    # is told of every website account again; and it would give the accounts to
    # come the numbers of those made since the backup, which the app holds and
    # refuses with another creation time, so the numbers go on past them.
    class AfterRestore
      # How far on. Nothing here says which number the app holds last: the
      # accounts since the backup are in no table any more. The app takes 120
      # new ones an hour, and backups are kept for 8 weeks: 161,280 at the most.
      STEP = 1_000_000
      SEQUENCE = "pg_get_serial_sequence('accounts', 'id')"

      # The lines for the operator's screen. The numbers first: from then on no
      # account is made under one the app may hold.
      def call
        last = ActiveRecord::Base.connection.select_value("SELECT setval(#{SEQUENCE}, nextval(#{SEQUENCE}) + #{STEP})")
        WebsiteAccountNotice.make_missing
        accounts = WebsiteAccountNotice.tell_all_again
        ["New accounts have numbers above #{last}: the store app may hold accounts made since the backup under the ones before.",
         "#{accounts} website #{'account'.pluralize(accounts)} #{accounts == 1 ? 'is' : 'are'} told to the store app again, from the next minute on."]
      end
    end
  end
end
