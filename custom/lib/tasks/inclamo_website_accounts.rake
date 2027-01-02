# frozen_string_literal: true

namespace :inclamo do
  namespace :website_accounts do
    desc "Make an account of the operator's own for a website, and print its number and the link to set a password: " \
         'inclamo:website_accounts:make[email,website,language,name], as make[person@example.com,example.com,en,Olena Kovalenko], ' \
         'or for a person without a website make[person@example.com,,en,Olena Kovalenko]'
    task :make, [:email, :website, :language, :name] => :environment do |_task, args|
      command = Inclamo::Provisioning::OperatorWebsiteAccount.new(email: args[:email], website: args[:website], language: args[:language],
                                                                  name: args[:name])
      command.call.each { |line| puts line }
    rescue Inclamo::Provisioning::OperatorWebsiteAccount::Refused => e
      abort "Not made: #{e.message}"
    rescue StandardError => e
      # Not left to rake: an error tracker is told of it with the command as it
      # was typed, and the person's email is in it.
      Rails.logger.error("[inclamo] website account command failed: #{e.class} at #{e.backtrace&.first}")
      abort "The command failed: #{e.class}: #{e.message}. Run it again: it finds what was made, and makes what was not."
    end

    desc 'What the store app confirmed of the website accounts, which of them wait or are stopped and why, and which settings are missing'
    task status: :environment do
      Inclamo::WebsiteAccountNotices::Status.new.lines.each { |line| puts line }
    end

    desc 'Tell the store app again of a website account that the command above lists as stopped: ' \
         'inclamo:website_accounts:retry[account_id], as retry[42]'
    task :retry, [:account_id] => :environment do |_task, args|
      puts Inclamo::WebsiteAccountNotices::Status.new.retry!(args[:account_id])
    rescue Inclamo::WebsiteAccountNotices::Status::Refused => e
      abort "Not started again: #{e.message}"
    end

    desc 'Tell the store app of every website account again, with its articles: after the app refused or did not take what it takes now'
    task tell_again: :environment do
      puts Inclamo::WebsiteAccountNotices.tell_again
    end

    desc 'After a restore from backup, tell the store app of every website account again, ' \
         'and give new accounts numbers above those the app may hold'
    task after_restore: :environment do
      Inclamo::WebsiteAccountNotices::AfterRestore.new.call.each { |line| puts line }
    end
  end
end
