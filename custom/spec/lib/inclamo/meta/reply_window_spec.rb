# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/late_reply_helpers')

RSpec.describe Inclamo::Meta::ReplyWindow do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox_for(account) }

  around { |example| freeze_time { example.run } }

  def decided(age, listed: true)
    chat = create_chat(inbox, wrote_at: age && (Time.current - age))
    approving(*(listed ? [account] : [])) do
      window = described_class.for(chat)
      [window.state, window.reason]
    end
  end

  it 'names the accounts whose people may answer late, or all, and none by default' do
    offered = [nil, ' , ', '7, 12', '*'].map do |accounts|
      with_modified_env(INCLAMO_META_HUMAN_AGENT_ACCOUNTS: accounts) { [described_class.offered_to?(12), described_class.offered_to?(1)] }
    end

    expect(offered).to eq([[false, false], [false, false], [true, false], [true, true]])
  end

  it 'is ordinary for 24 hours to the second, whether the account is listed or not' do
    [true, false].each do |listed|
      expect(decided(1.minute, listed: listed)).to eq(['open', nil])
      expect(decided(24.hours, listed: listed)).to eq(['open', nil])
    end
  end

  it 'is late from there until seven days have passed, for a listed account' do
    expect(decided(24.hours + 1.second)).to eq(['late', nil])
    expect(decided(7.days - 1.second)).to eq(['late', nil])
    expect(decided(7.days)).to eq(%w[closed too_late])
    expect(decided(30.days)).to eq(%w[closed too_late])
  end

  it 'is closed after 24 hours for an account that is not listed' do
    expect(decided(24.hours + 1.second, listed: false)).to eq(%w[closed not_approved])
    expect(decided(7.days - 1.second, listed: false)).to eq(%w[closed not_approved])
    expect(decided(7.days, listed: false)).to eq(%w[closed too_late])
  end

  it 'is closed while the shopper has never written' do
    expect(decided(nil)).to eq(%w[closed never_wrote])
  end

  it "does not count what the store wrote, and takes the shopper's last message" do
    chat = create_chat(inbox, wrote_at: 3.days.ago)
    create_reply(chat, created_at: 1.hour.ago)
    approving(account) { expect(described_class.for(chat)).to be_late }

    shopper_writes(chat)
    approving(account) { expect(described_class.for(chat)).to be_open }
  end

  it 'counts what the same shopper wrote in another conversation of the inbox, and nobody else' do
    chat = create_chat(inbox, wrote_at: 2.days.ago)
    create_chat(inbox, wrote_at: 1.hour.ago)
    approving(account) { expect(described_class.for(chat)).to be_late }

    create_chat(inbox, wrote_at: 2.hours.ago, contact_inbox: chat.contact_inbox)
    approving(account) { expect(described_class.for(chat).as_json).to include(state: 'open', until: 22.hours.from_now) }
  end

  it 'says when it ends, and how long that is' do
    late = create_chat(inbox, wrote_at: 2.days.ago)

    approving(account) do
      expect(described_class.for(late).as_json).to eq(state: 'late', reason: nil, until: 5.days.from_now, seconds_left: 5.days.to_i)
    end
    expect(described_class.for(late).as_json).to eq(state: 'closed', reason: 'not_approved', until: nil, seconds_left: nil)
  end

  it 'refuses a late message nobody typed, and says why in the language of the account' do
    late = create_chat(inbox, wrote_at: 2.days.ago)
    account.update!(locale: 'uk')

    approving(account) do
      window = described_class.for(late.reload)
      expect(window.refusal(typed: true)).to be_nil
      expect(window.refusal(typed: false)).to eq(I18n.t('inclamo.meta_replies.typed_only', locale: :uk))
    end
    expect(described_class.for(late).refusal(typed: true)).to eq(I18n.t('inclamo.meta_replies.not_approved', locale: :uk))
  end

  it 'decides nothing for other channels' do
    others = [create(:channel_instagram, account: account).inbox, create(:inbox, account: account),
              create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false).inbox]

    approving('*') { others.each { |other| expect(described_class.for(create(:conversation, account: account, inbox: other))).to be_nil } }
  end

  it 'has the same words in both languages' do
    en, uk = %i[en uk].map { |locale| I18n.t('inclamo.meta_replies', locale: locale) }

    expect(en.keys).to match_array(%i[never_wrote not_approved too_late typed_only])
    expect(uk.keys).to match_array(en.keys)
    expect(uk.values & en.values).to be_empty
  end
end
