# frozen_string_literal: true

require 'rails_helper'
require 'rake'

# The operator's one run for the storefront chats made before a new one got
# settings of its own.
RSpec.describe 'inclamo:provisioning:storefront_chat_settings' do
  let(:account) { create(:account, custom_attributes: { 'timezone' => 'Europe/Lisbon' }) }
  # As the helpdesk made it before: Chatwoot's defaults.
  let(:inbox) { storefront_inbox_of(account, 'example-store.myshopify.com') }
  let(:task) do
    name = 'inclamo:provisioning:storefront_chat_settings'
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_provisioning.rake') unless Rake::Task.task_defined?(name)
    Rake::Task[name]
  end

  def storefront_inbox_of(account, domain)
    Inclamo::Provisioning.link!(domain, account.id)
    channel = Channel::WebWidget.create!(account_id: account.id, website_url: "https://#{domain}")
    account.inboxes.create!(name: account.name, channel: channel).tap do |inbox|
      Inclamo::ProvisionedAccount.find_by!(shop_domain: domain).update!(storefront_inbox: inbox)
    end
  end

  def run
    task.reenable
    task.invoke
    inbox.reload
    inbox.channel.reload
  end

  before { inbox }

  it 'gives a chat nobody changed the settings a new one starts with' do
    expect { run }.to output("example-store.myshopify.com: feature_flags, reply_time, working_hours_enabled, timezone\n").to_stdout

    expect(inbox).to have_attributes(working_hours_enabled: true, timezone: 'Europe/Lisbon')
    expect(inbox.channel).to have_attributes(reply_time: 'in_a_day', selected_feature_flags: %i[attachments emoji_picker])
    expect { run }.to output("example-store.myshopify.com: nothing to change\n").to_stdout
  end

  it 'leaves what the team chose, one setting at a time' do
    inbox.channel.update!(reply_time: 'in_a_few_hours', selected_feature_flags: %i[end_conversation])

    expect { run }.to output(/: working_hours_enabled, timezone$/).to_stdout

    expect(inbox.channel).to have_attributes(reply_time: 'in_a_few_hours', selected_feature_flags: %i[end_conversation])
  end

  it 'leaves hours the team edited or a time zone it chose, also while the hours are off' do
    inbox.working_hours.find_by!(day_of_week: 6).update!(closed_all_day: false, open_hour: 10, open_minutes: 0, close_hour: 14, close_minutes: 0)
    expect { run }.to output(/: feature_flags, reply_time$/).to_stdout
    expect(inbox).to have_attributes(working_hours_enabled: false, timezone: 'UTC')

    other = create(:account, custom_attributes: { 'timezone' => 'Europe/Lisbon' })
    chosen = storefront_inbox_of(other, 'other-store.myshopify.com')
    chosen.update!(timezone: 'Asia/Tokyo')
    expect { run }.to output(/other-store\.myshopify\.com: feature_flags, reply_time$/).to_stdout
    expect(chosen.reload).to have_attributes(working_hours_enabled: false, timezone: 'Asia/Tokyo')
  end

  it 'leaves the hours off when nobody gave the account\'s time zone' do
    account.update!(custom_attributes: {})

    expect { run }.to output(/: feature_flags, reply_time$/).to_stdout

    expect(inbox).to have_attributes(working_hours_enabled: false, timezone: 'UTC')
  end

  it 'does not touch the other website inboxes of the account' do
    own = create(:channel_widget, account: account).inbox

    expect { run }.to output.to_stdout

    expect(own.reload).to have_attributes(working_hours_enabled: false, timezone: 'UTC')
    expect(own.channel.reload).to have_attributes(reply_time: 'in_a_few_minutes', end_conversation: true)
  end
end
