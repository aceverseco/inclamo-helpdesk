# frozen_string_literal: true

# Prepares a fresh helpdesk for the end-to-end tests: one account, an
# administrator and an agent with the passwords given in the environment, and
# the installation's first-run page closed. Fed to `rails runner -` by
# e2e/run.sh; safe to run again.
account = Account.find_or_create_by!(name: 'E2E')
{ 'ADMIN' => :administrator, 'AGENT' => :agent }.each do |key, role|
  email = ENV.fetch("STAND_#{key}_EMAIL")
  password = ENV.fetch("STAND_#{key}_PASSWORD")
  user = User.find_by(email: email) || User.new(email: email, name: "E2E #{key.capitalize}")
  user.assign_attributes(password: password, password_confirmation: password, confirmed_at: Time.current)
  user.save!
  AccountUser.find_or_create_by!(account: account, user: user) { |member| member.role = role }
end

# A second administrator, for what two administrators see of shared settings.
second_email = ENV.fetch('STAND_SECOND_ADMIN_EMAIL')
second_password = ENV.fetch('STAND_SECOND_ADMIN_PASSWORD')
second = User.find_by(email: second_email) || User.new(email: second_email, name: 'E2E Second Admin')
second.assign_attributes(password: second_password, password_confirmation: second_password, confirmed_at: Time.current)
second.save!
AccountUser.find_or_create_by!(account: account, user: second) { |member| member.role = :administrator }

# The installation's super administrator, a member of no account.
super_email = ENV.fetch('STAND_SUPER_ADMIN_EMAIL')
super_password = ENV.fetch('STAND_SUPER_ADMIN_PASSWORD')
super_admin = SuperAdmin.find_by(email: super_email) || SuperAdmin.new(email: super_email, name: 'E2E Super Admin')
super_admin.assign_attributes(password: super_password, password_confirmation: super_password, confirmed_at: Time.current)
super_admin.save!

# Emails a stranger registered on Chatwoot's sign-up page, which is closed
# here, and never confirmed: what the store app's requests make of such a user
# is under test. Each has the password, a session, the API key and the letter
# that e2e/lib/app.mjs (`registered`) knows. One has a second factor too, one
# asked for the user to be moved to another email, and one still has the
# account its registration made, with a colleague in it, who is confirmed. Two
# are at gmail.com, for coming in with Google, and can be nobody's: Google gives
# out no address with a hyphen. The last one signs up by e-mail.
registered_password = ENV.fetch('STAND_REGISTERED_PASSWORD')
registered = lambda do |name, at: 'example.test', **attributes|
  email = "e2e-registered-#{name}@#{at}"
  user = User.find_by(email: email) || User.new(email: email)
  user.skip_confirmation_notification!
  user.assign_attributes(name: 'E2E Somebody Else', password: registered_password, confirmed_at: nil, confirmation_token: "letter-#{name}", **attributes)
  user.save!
  user
end
%w[home link keys factor moved outsider twins account entry enforced website google signup mail].each do |name|
  session = { 'token' => DeviseTokenAuth::TokenFactory.token_hash(registered_password), 'expiry' => 1.day.from_now.to_i }
  user = registered.call(name, at: %w[google signup].include?(name) ? 'gmail.com' : 'example.test', tokens: { 'e2e-registered' => session })
  AccessToken.find_by!(owner: user).update!(token: "#{name}-#{registered_password}")
  AccountUser.where(user: user).delete_all
end
User.find_by!(email: 'e2e-registered-moved@example.test').update_columns(unconfirmed_email: 'e2e-stranger@example.test')
User.find_by!(email: 'e2e-registered-factor@example.test').tap do |user|
  user.enable_two_factor!
  user.update!(otp_required_for_login: true)
end
registered_account = Account.find_or_create_by!(name: 'E2E Registered')
[User.find_by!(email: 'e2e-registered-account@example.test'),
 registered.call('colleague', confirmed_at: Time.current, confirmation_token: nil)].each do |user|
  AccountUser.find_or_create_by!(account: registered_account, user: user) { |member| member.role = :administrator }
end

# An empty account for onboarding; no customer channel or conversation exists.
setup_account = Account.find_or_create_by!(name: 'E2E Setup')
admin = User.find_by!(email: ENV.fetch('STAND_ADMIN_EMAIL'))
AccountUser.find_or_create_by!(account: setup_account, user: admin) { |member| member.role = :administrator }

# An account with two Facebook Pages for the gallery of published posts. The
# agent works in the inbox of the first Page only, and the second
# administrator is an agent here, with no inbox: who sees which Page is under
# test. The Pages, the Instagram account and the tokens are invented; the
# stand-in Meta is told the same ones (e2e/lib/meta.mjs).
meta_account = Account.find_or_create_by!(name: 'E2E Meta')
agent = User.find_by!(email: ENV.fetch('STAND_AGENT_EMAIL'))
{ admin => :administrator, agent => :agent, second => :agent }.each do |user, role|
  AccountUser.find_or_create_by!(account: meta_account, user: user) { |member| member.role = role }
end
[
  { page_id: '118000000000901', instagram_id: '17841400000000901', name: 'E2E Lamps', members: [agent] },
  { page_id: '118000000000902', instagram_id: nil, name: 'E2E Outlet', members: [] }
].each do |page|
  token = "e2e-page-token-#{page[:page_id]}"
  channel = meta_account.facebook_pages.find_or_initialize_by(page_id: page[:page_id])
  # A new Page inbox subscribes the Page to webhooks at Facebook once it is
  # saved; an invented token has nothing to ask there.
  channel.define_singleton_method(:subscribe) { true }
  channel.update!(instagram_id: page[:instagram_id], page_access_token: token, user_access_token: token)
  inbox = Inbox.find_or_create_by!(account: meta_account, channel: channel) { |made| made.name = page[:name] }
  page[:members].each { |user| InboxMember.find_or_create_by!(inbox: inbox, user: user) }
end

# The installation's Facebook app, the one the stand-in Meta knows
# (dev/docker-compose.e2e.yaml). The empty rows Chatwoot is installed with would
# win over the environment.
%w[FB_APP_ID FB_APP_SECRET].each do |name|
  InstallationConfig.find_or_initialize_by(name: name).update!(value: ENV.fetch(name))
end

# Two accounts for the comments page, both without an inbox: every test connects
# Pages of its own (e2e/tests/meta-comment-*.spec.mjs). In the first the
# agent and the second administrator are agents, and the AI may answer comments;
# the second account is for a Page connected twice, and people answer there
# (INCLAMO_META_COMMENT_AI_ACCOUNTS in e2e/run.sh).
{ 'E2E Comments' => { admin => :administrator, agent => :agent, second => :agent },
  'E2E Comments Second' => { admin => :administrator } }.each do |name, members|
  comments_account = Account.find_or_create_by!(name: name)
  members.each { |user, role| AccountUser.find_or_create_by!(account: comments_account, user: user) { |member| member.role = role } }
end

# Shoppers of a Page who last wrote some days ago, each in a conversation of one
# test (e2e/tests/meta-human-agent.spec.mjs): Chatwoot asks Meta itself who wrote,
# so no message of theirs can come in, and none can be made older. They are
# written past Chatwoot's callbacks, which would send the bot's one at once.
late_account = Account.find_or_create_by!(name: 'E2E Late Replies')
{ admin => :administrator, agent => :agent }.each do |user, role|
  AccountUser.find_or_create_by!(account: late_account, user: user) { |member| member.role = role }
end
late_page = late_account.facebook_pages.find_or_initialize_by(page_id: '118000000000903')
late_page.define_singleton_method(:subscribe) { true }
late_page.update!(page_access_token: 'e2e-page-token-118000000000903', user_access_token: 'e2e-page-token-118000000000903')
late_inbox = Inbox.find_or_create_by!(account: late_account, channel: late_page) { |made| made.name = 'E2E Kettles' }
InboxMember.find_or_create_by!(inbox: late_inbox, user: agent)
late_bot = AgentBot.find_or_create_by!(account: late_account, name: 'E2E Late Bot')
{ 'Two Days Ago' => 2.days, 'Approval Lost' => 2.days, 'Eight Days Ago' => 8.days, 'Answered By A Bot' => 2.days }.each_with_index do |(name, age), index|
  contact = Contact.find_or_create_by!(account: late_account, name: name)
  contact_inbox = ContactInbox.find_or_create_by!(contact: contact, inbox: late_inbox, source_id: "11800000000091#{index}")
  next if contact_inbox.conversations.exists?

  conversation = Conversation.create!(account: late_account, inbox: late_inbox, contact: contact, contact_inbox: contact_inbox, assignee: agent)
  row = { account_id: late_account.id, inbox_id: late_inbox.id, conversation_id: conversation.id, updated_at: Time.current }
  Message.insert!({ **row, message_type: :incoming, content: 'Where is my parcel?', sender_type: 'Contact', sender_id: contact.id, created_at: age.ago })
  next unless name == 'Answered By A Bot'

  Message.insert!({ **row, message_type: :outgoing, content: 'An automatic answer', sender_type: 'AgentBot', sender_id: late_bot.id, status: :failed,
                    content_attributes: { external_error: 'Facebook did not answer' }, created_at: age.ago + 1.minute })
end

# An account for WhatsApp numbers. Its tests connect numbers of their own
# (e2e/tests/whatsapp-cloud-support.spec.mjs), except two that have to be here
# before: one with a conversation from two days ago, and one connected without
# an App secret, as before the helpdesk asked for it. The numbers, ids, tokens and
# secrets are invented; the stand-in Meta is told the same ones (e2e/lib/whatsapp.mjs).
whatsapp_account = Account.find_or_create_by!(name: 'E2E WhatsApp')
{ admin => :administrator, agent => :agent }.each do |user, role|
  AccountUser.find_or_create_by!(account: whatsapp_account, user: user) { |member| member.role = role }
end
boots, = [{ digits: '901', name: 'E2E Boots', app_secret: 'e2e-secret-of-app-901' }, { digits: '902', name: 'E2E Socks' }].map do |number|
  channel = whatsapp_account.whatsapp_channels.find_or_initialize_by(phone_number: "+380440000#{number[:digits]}")
  # A number that is saved asks Meta about itself; nobody answers for it yet.
  channel.define_singleton_method(:sync_templates) { true }
  channel.assign_attributes(
    provider: 'whatsapp_cloud',
    provider_config: { api_key: "EAAe2eTokenOfNumber#{number[:digits]}", app_secret: number[:app_secret], phone_number_id: "1020000000000#{number[:digits]}",
                       business_account_id: "1010000000000#{number[:digits]}", webhook_verify_token: "e2e-verify-#{number[:digits]}", source: 'manual_setup_v2' }.compact
  )
  channel.save!(validate: false)
  Inbox.find_or_create_by!(account: whatsapp_account, channel: channel) { |made| made.name = number[:name] }.tap do |inbox|
    InboxMember.find_or_create_by!(inbox: inbox, user: agent)
  end
end

olena = whatsapp_account.contacts.find_or_create_by!(phone_number: '+380500000901') { |made| made.name = 'Olena Example' }
of_boots = ContactInbox.find_or_create_by!(contact: olena, inbox: boots, source_id: '380500000901')
earlier = Conversation.find_or_create_by!(account: whatsapp_account, inbox: boots, contact: olena, contact_inbox: of_boots)
earlier.messages.find_or_create_by!(account: whatsapp_account, inbox: boots, message_type: :incoming, sender: olena, source_id: 'wamid.E2Etwodaysago') do |made|
  made.content = 'Do you have the brown boots in size 38?'
end
earlier.messages.update_all(created_at: 2.days.ago)
earlier.update_columns(created_at: 2.days.ago, last_activity_at: 2.days.ago)

# A store whose account and storefront chat were there before a new chat got a
# start of its own, as an upgrade finds them: a chat with Chatwoot's defaults.
# Then the operator's one run for older chats (docs/app-provisioning-setup.md),
# which the tests cannot start (e2e/tests/default-website-widget.spec.mjs).
older_domain = 'e2e-older-store.myshopify.com'
older_account = Account.find_or_create_by!(name: 'E2E Older Store')
AccountUser.find_or_create_by!(account: older_account, user: admin) { |member| member.role = :administrator }
older_store = Inclamo::ProvisionedAccount.for_store(older_domain) || Inclamo::Provisioning.link!(older_domain, older_account.id)
unless older_store.storefront_inbox
  channel = Channel::WebWidget.create!(account: older_account, website_url: "https://#{older_domain}")
  older_store.update!(storefront_inbox: older_account.inboxes.create!(name: older_account.name, channel: channel, created_at: 2.days.ago))
end
Inclamo::Provisioning::StorefrontSettingsReport.new(1.day.ago.utc.iso8601).each_line { |line| warn "e2e: #{line}" }

# The installation's own Meta app for connecting a number in Meta's window: set
# up, and offered to nobody in this helpdesk (docs/whatsapp.md).
{ 'WHATSAPP_APP_ID' => '118000000000991', 'WHATSAPP_CONFIGURATION_ID' => '118000000000992' }.each do |name, value|
  InstallationConfig.find_or_initialize_by(name: name).update!(value: value)
end

# An account whose AI agent takes no voice calls for a time, and one with a
# connection of its own beside it. Their websites and connections are made by the
# tests (e2e/tests/widget-voice-availability.spec.mjs).
['E2E Voice', 'E2E Voice Neighbour'].each do |name|
  AccountUser.find_or_create_by!(account: Account.find_or_create_by!(name: name), user: admin) { |member| member.role = :administrator }
end

# Until this flag is gone, Chatwoot serves a page on which anyone who reaches
# the instance can create its super administrator.
Redis::Alfred.delete(Redis::Alfred::CHATWOOT_INSTALLATION_ONBOARDING)

puts "E2E_COMMENTS_ACCOUNT_ID=#{Account.find_by!(name: 'E2E Comments').id}"
puts "E2E_ACCOUNT_ID=#{account.id}"
