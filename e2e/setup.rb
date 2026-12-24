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

# The store of the comments under posts (e2e/lib/comments.mjs): one Page with its
# Instagram account, whose inbox the administrator and the agent work in. The
# tests set its comments up themselves, as an administrator does.
commented_account = Account.find_or_create_by!(name: 'E2E Social Comments')
{ admin => :administrator, agent => :agent }.each do |user, role|
  AccountUser.find_or_create_by!(account: commented_account, user: user) { |member| member.role = role }
end
commented = commented_account.facebook_pages.find_or_initialize_by(page_id: '118000000000990')
commented.define_singleton_method(:subscribe) { true }
commented.update!(instagram_id: '17841400000000990', page_access_token: 'e2e-page-token-118000000000990', user_access_token: 'e2e-user-token')
commented_inbox = Inbox.find_or_create_by!(account: commented_account, channel: commented) { |made| made.name = 'E2E Comments Page' }
[admin, agent].each { |user| InboxMember.find_or_create_by!(inbox: commented_inbox, user: user) }

# The installation's Facebook app, the one the stand-in Meta knows
# (dev/docker-compose.e2e.yaml). The empty rows Chatwoot is installed with would
# win over the environment.
%w[FB_APP_ID FB_APP_SECRET].each do |name|
  InstallationConfig.find_or_initialize_by(name: name).update!(value: ENV.fetch(name))
end

# Two accounts for the comments page, both without an inbox: every test connects
# Pages of its own (e2e/tests/meta-comment-access.spec.mjs). In the first the
# agent and the second administrator are agents; the second account is for a
# Page connected twice.
{ 'E2E Comments' => { admin => :administrator, agent => :agent, second => :agent },
  'E2E Comments Second' => { admin => :administrator } }.each do |name, members|
  comments_account = Account.find_or_create_by!(name: name)
  members.each { |user, role| AccountUser.find_or_create_by!(account: comments_account, user: user) { |member| member.role = role } }
end

# Until this flag is gone, Chatwoot serves a page on which anyone who reaches
# the instance can create its super administrator.
Redis::Alfred.delete(Redis::Alfred::CHATWOOT_INSTALLATION_ONBOARDING)

puts "E2E_ACCOUNT_ID=#{account.id}"
