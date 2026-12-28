# frozen_string_literal: true

namespace :inclamo do
  namespace :website_accounts do
    desc "Make an account of the operator's own for a website, and print its number and the link to set a password: " \
         'inclamo:website_accounts:make[email,website,language], as make[person@example.com,example.com,en]'
    task :make, [:email, :website, :language] => :environment do |_task, args|
      command = Inclamo::Provisioning::OperatorWebsiteAccount.new(email: args[:email], website: args[:website], language: args[:language])
      command.call.each { |line| puts line }
    rescue Inclamo::Provisioning::OperatorWebsiteAccount::Refused => e
      abort "Not made: #{e.message}"
    rescue StandardError => e
      # Not left to rake: an error tracker is told of it with the command as it
      # was typed, and the person's email is in it.
      Rails.logger.error("[inclamo] website account command failed: #{e.class} at #{e.backtrace&.first}")
      abort "The command failed: #{e.class}: #{e.message}. Run it again: it finds what was made, and makes what was not."
    end
  end
end
