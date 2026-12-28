# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The operator's one run for the storefront chats made before a new one got
# settings of its own.
RSpec.describe 'inclamo:provisioning:storefront_chat_settings' do # rubocop:disable RSpec/DescribeClass
  include AiServiceStubs

  let(:account) { create(:account, custom_attributes: { 'timezone' => 'Europe/Lisbon' }) }
  # As the helpdesk made it before: Chatwoot's defaults.
  let(:inbox) { storefront_inbox_of(account, 'example-store.myshopify.com') }
  let(:upgrade) { 1.day.ago }
  let(:task) do
    name = 'inclamo:provisioning:storefront_chat_settings'
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_provisioning.rake') unless Rake::Task.task_defined?(name)
    Rake::Task[name]
  end

  def storefront_inbox_of(account, domain, made: 2.days.ago)
    Inclamo::Provisioning.link!(domain, account.id)
    channel = Channel::WebWidget.create!(account_id: account.id, website_url: "https://#{domain}")
    account.inboxes.create!(name: account.name, channel: channel, created_at: made).tap do |inbox|
      Inclamo::ProvisionedAccount.find_by!(shop_domain: domain).update!(storefront_inbox: inbox)
    end
  end

  def run(*args)
    args = [upgrade.utc.iso8601] if args.empty?
    task.reenable
    task.invoke(*args)
    inbox.reload
    inbox.channel.reload
  end

  before { inbox }

  it 'gives a chat nobody changed, where the AI agent answers, the settings a new one starts with' do
    connect_ai_agent(account, [inbox])

    expect { run }.to output(<<~LINES).to_stdout
      example-store.myshopify.com, account #{account.id}: changed feature_flags, reply_time, working_hours_enabled, timezone
      1 store: 1 changed, 0 with nothing to change, 0 failed
    LINES

    expect(inbox).to have_attributes(working_hours_enabled: true, timezone: 'Europe/Lisbon')
    expect(inbox.channel).to have_attributes(reply_time: 'in_a_day', selected_feature_flags: %i[attachments emoji_picker])
    expect { run }.to output(<<~LINES).to_stdout
      example-store.myshopify.com, account #{account.id}: nothing to change
      1 store: 0 changed, 1 with nothing to change, 0 failed
    LINES
  end

  it 'leaves the hours off where the AI agent does not answer, so that the widget does not say the team is away while it answers' do
    expect { run }.to output(/: changed feature_flags, reply_time$/).to_stdout
    expect(inbox).to have_attributes(working_hours_enabled: false, timezone: 'UTC')

    # The agent answers in another inbox of the account, and then no more anywhere.
    connection = connect_ai_agent(account, [create(:inbox, account: account)])
    expect { run }.to output(/: nothing to change$/).to_stdout
    connection.update!(inbox_ids: [inbox.id], state: 'disconnected')
    expect { run }.to output(/: nothing to change$/).to_stdout
    expect(inbox).to have_attributes(working_hours_enabled: false, timezone: 'UTC')
  end

  it 'leaves what the team chose, one setting at a time' do
    connect_ai_agent(account, [inbox])
    inbox.channel.update!(reply_time: 'in_a_few_hours', selected_feature_flags: %i[end_conversation])

    expect { run }.to output(/: changed working_hours_enabled, timezone$/).to_stdout

    expect(inbox.channel).to have_attributes(reply_time: 'in_a_few_hours', selected_feature_flags: %i[end_conversation])
  end

  it 'leaves hours the team edited or a time zone it chose, also while the hours are off' do
    connect_ai_agent(account, [inbox])
    inbox.working_hours.find_by!(day_of_week: 6).update!(closed_all_day: false, open_hour: 10, open_minutes: 0, close_hour: 14, close_minutes: 0)
    expect { run }.to output(/: changed feature_flags, reply_time$/).to_stdout
    expect(inbox).to have_attributes(working_hours_enabled: false, timezone: 'UTC')

    other = create(:account, custom_attributes: { 'timezone' => 'Europe/Lisbon' })
    chosen = storefront_inbox_of(other, 'other-store.myshopify.com')
    connect_ai_agent(other, [chosen])
    chosen.update!(timezone: 'Asia/Tokyo')
    expect { run }.to output(/^other-store\.myshopify\.com, account #{other.id}: changed feature_flags, reply_time$/).to_stdout
    expect(chosen.reload).to have_attributes(working_hours_enabled: false, timezone: 'Asia/Tokyo')
  end

  it 'leaves the hours off when nobody gave the account\'s time zone' do
    connect_ai_agent(account, [inbox])
    account.update!(custom_attributes: {})

    expect { run }.to output(/: changed feature_flags, reply_time$/).to_stdout

    expect(inbox).to have_attributes(working_hours_enabled: false, timezone: 'UTC')
  end

  it 'gives an older chat no colour, greeting, starters or voice of a new one' do
    connect_ai_agent(account, [inbox])
    look = inbox.channel.attributes.slice('widget_color', 'welcome_title', 'welcome_tagline')
    expect(look).to eq('widget_color' => '#1f93ff', 'welcome_title' => nil, 'welcome_tagline' => nil)

    expect { run }.to output(/^1 store: 1 changed/).to_stdout

    expect(inbox.channel.attributes).to include(look)
    expect(Inclamo::WebsiteWidget.find_by(inbox_id: inbox.id)).to be_nil
    expect(Inclamo::WebsiteWidget.for_public(inbox)).to eq({})
  end

  it 'leaves the widget a team published in an older chat as it is' do
    inbox.channel.update!(widget_color: '#0f766e', welcome_title: 'The workshop')
    published = { 'voice' => false, 'starters' => [{ 'id' => 'own', 'label' => 'Ask us', 'message' => 'I have a question.', 'enabled' => true }] }
    widget = Inclamo::WebsiteWidget.create!(account: account, inbox: inbox, settings: published)

    expect { run }.to output(/^1 store: 1 changed/).to_stdout

    expect(inbox.channel).to have_attributes(widget_color: '#0f766e', welcome_title: 'The workshop')
    expect(widget.reload.settings).to eq(published)
  end

  it 'does not touch the other website inboxes of the account' do
    own = create(:channel_widget, account: account).inbox
    own.update!(created_at: 2.days.ago)
    connect_ai_agent(account, [inbox, own])

    expect { run }.to output(/^1 store: 1 changed/).to_stdout

    expect(own.reload).to have_attributes(working_hours_enabled: false, timezone: 'UTC')
    expect(own.channel.reload).to have_attributes(reply_time: 'in_a_few_minutes', end_conversation: true)
  end

  it 'does not touch a chat made after the time given to it, whose team went back to a default' do
    later = storefront_inbox_of(create(:account), 'later-store.myshopify.com', made: 1.hour.ago)

    expect { run }.to output(/\Aexample-store\.myshopify\.com, .*\n1 store: 1 changed, 0 with nothing to change, 0 failed\n\z/).to_stdout

    expect(later.reload.channel).to have_attributes(reply_time: 'in_a_few_minutes', end_conversation: true)
  end

  it 'changes nothing without a time, with one that does not say its zone and with one that is not past' do
    [nil, '', 'yesterday', '2026-01-31', '2026-01-31T09:30:00', '2026-13-31T09:30:00Z', 1.hour.from_now.utc.iso8601].each do |time|
      expect { run(time) }.to(raise_error(SystemExit).and(output(/\AName the time of the upgrade/).to_stderr), time.inspect)
    end

    expect(inbox.channel.reload).to have_attributes(reply_time: 'in_a_few_minutes', end_conversation: true)
  end

  it 'takes a time in any zone as the moment it is' do
    # Both name the hour in which the chat was made, on either side of it.
    made = inbox.created_at
    before = (made - 10.minutes).in_time_zone('Asia/Tokyo').iso8601
    after = (made + 10.minutes).in_time_zone('America/New_York').iso8601

    expect { run(before) }.to output("0 stores: 0 changed, 0 with nothing to change, 0 failed\n").to_stdout
    expect { run(after) }.to output(/^1 store: 1 changed/).to_stdout
  end

  it 'tells of a chat that cannot be saved and goes on with the next' do
    failing = inbox
    other = create(:account)
    next_one = storefront_inbox_of(other, 'other-store.myshopify.com')
    allow(Inclamo::Provisioning::StorefrontChatSettings).to receive(:complete!).and_wrap_original do |original, one|
      raise ActiveRecord::LockWaitTimeout, 'the row is held' if one.id == failing.id

      original.call(one)
    end

    expect { run }.to output(<<~LINES).to_stdout
      example-store.myshopify.com, account #{account.id}: not changed, ActiveRecord::LockWaitTimeout
      other-store.myshopify.com, account #{other.id}: changed feature_flags, reply_time
      2 stores: 1 changed, 0 with nothing to change, 1 failed
    LINES

    expect(inbox.channel).to have_attributes(reply_time: 'in_a_few_minutes', end_conversation: true)
    expect(next_one.reload.channel).to have_attributes(reply_time: 'in_a_day', end_conversation: false)
  end
end
