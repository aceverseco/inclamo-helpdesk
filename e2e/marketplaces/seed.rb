# frozen_string_literal: true

# Prepares the disposable stack of e2e/marketplaces for its tests: two accounts
# with an administrator each, an agent in the first, and the installation's
# first-run page closed. Fed to `rails runner -` by prepare.sh; safe to run
# again. The people are those of compose.yaml.
unless ENV['INCLAMO_E2E'] == '1' && ENV['INCLAMO_MARKETPLACE_PROM_URL'] == 'http://stand-in-marketplaces:8094/prom'
  raise 'Only the isolated stack of e2e/marketplaces is prepared like this'
end

person = lambda do |key, name|
  email = ENV.fetch("STAND_#{key}_EMAIL")
  password = ENV.fetch("STAND_#{key}_PASSWORD")
  User.find_or_initialize_by(email: email).tap do |user|
    user.update!(name: name, password: password, password_confirmation: password, confirmed_at: Time.current)
  end
end

accounts = {
  'E2E_ACCOUNT_ID' => ['Example Lamps', { person.call('ADMIN', 'Example Administrator') => :administrator,
                                          person.call('AGENT', 'Example Agent') => :agent }],
  'E2E_SECOND_ACCOUNT_ID' => ['Example Kettles', { person.call('SECOND_ADMIN', 'Second Administrator') => :administrator }]
}
accounts.each do |variable, (name, members)|
  account = Account.find_or_create_by!(name: name)
  members.each { |user, role| AccountUser.find_or_create_by!(account: account, user: user) { |member| member.role = role } }
  puts "#{variable}=#{account.id}"
end

# Until this flag is gone, Chatwoot serves a page on which anyone who reaches
# the instance can create its super administrator.
Redis::Alfred.delete(Redis::Alfred::CHATWOOT_INSTALLATION_ONBOARDING)
