# frozen_string_literal: true

namespace :inclamo do
  namespace :ai do
    desc 'Connect an account without a store for filed calls only: inclamo:ai:connect_calls_only[account_id,service_url]'
    task :connect_calls_only, [:account_id, :service_url] => :environment do |_task, args|
      record = Inclamo::Ai::CallsOnly.connect!(args[:account_id], args[:service_url])
      bot = record.agent_bot
      puts "Account #{record.account_id} is connected for calls only: Phone inbox #{record.phone_inbox_id}, agent bot #{bot.id} (\"#{bot.name}\")."
      puts "The service files calls with POST /api/v1/accounts/#{record.account_id}/inclamo/calls and the agent bot's access token."
      puts "An administrator of the account finds the token in Settings → Bots → \"#{bot.name}\" → Edit; it is not printed here."
    rescue Inclamo::Ai::CallsOnly::Refused => e
      abort "Not connected: #{e.message}"
    end
  end
end
