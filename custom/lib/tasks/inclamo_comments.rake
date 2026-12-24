# frozen_string_literal: true

namespace :inclamo do
  namespace :comments do
    desc "How the AI agent does in an account's comments, in counts (reads only): inclamo:comments:agent_report[account_id]"
    task :agent_report, [:account_id] => :environment do |_task, args|
      account = Account.find_by(id: args[:account_id])
      abort 'Give the id of an account: inclamo:comments:agent_report[account_id]' unless account

      report = Inclamo::Comments::Agent::Trial.report(account.id)
      comments, hidden = report.values_at(:comments, :hidden)
      puts "Comments counted: #{comments[:counted]}, the first #{comments[:needed]} at most"
      puts "  acted on within 5 minutes of their arrival: #{comments[:in_time]} (#{comments[:share] || '-'} %)"
      puts "  acted on later: #{comments[:late]}"
      puts "  left to the team by the agent: #{comments[:left]}"
      puts "  to the team without a turn: #{comments[:passed]}"
      puts "Comments the agent hid by itself: #{hidden[:counted]}, the first #{hidden[:needed]} at most"
      puts "  shown again by the team: #{hidden[:brought_back]} (#{hidden[:share] || '-'} %)"
      puts "Turns of the agent so far: #{report[:turns]}"
      short = [comments, hidden].any? { |part| part[:counted] < part[:needed] }
      puts 'There are fewer than that yet, so the shares say little.' if short
    end
  end
end
