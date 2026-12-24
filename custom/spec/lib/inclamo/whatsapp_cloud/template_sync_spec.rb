# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_template_stubs')

RSpec.describe Inclamo::WhatsappCloud::TemplateSync do
  let(:account) { create(:account) }
  let(:old) { [meta_template(1), meta_template(2)] }
  let(:channel) { Channel::Whatsapp.find(create_whatsapp_inbox(account, templates: old).channel_id) }
  let(:kept) { -> { Channel::Whatsapp.find(channel.id).message_templates } }

  it 'takes every page, and asks for none after the last one' do
    templates = Array.new(3) { |index| meta_template(index + 10) }
    stub_template_list([templates[0]], next_page: 'TWO')
    stub_template_list([templates[1]], after: 'TWO', next_page: 'THREE')
    stub_template_list([templates[2]], after: 'THREE')

    expect(channel.sync_templates).to be(true)

    expect(kept.call).to eq(templates)
    expect(channel.message_templates).to eq(templates)
    expect(a_request(:get, /message_templates/)).to have_been_made.times(3)
  end

  it 'empties the list when Meta has no templates' do
    stub_template_list([])
    expect(account.reload.cache_keys).to be_present

    expect(channel.account).to receive(:update_cache_key).with('inbox')
    channel.sync_templates

    expect(kept.call).to eq([])
  end

  it 'keeps the old list when any page fails, notes the attempt and says so in the log' do
    failures = [{ status: 401, body: template_error(190, words: "Expired: #{WhatsappTemplateStubs::TOKEN}") }, { status: 500, body: '' },
                { status: 200, body: '{}' }, { status: 200, body: 'not JSON' }]
    failures.each do |failure|
      stub_template_list([meta_template(10)], next_page: 'TWO')
      stub_request(:get, "#{WhatsappTemplateStubs::FIRST_PAGE}&after=TWO").to_return(**failure)
      channel.update_columns(message_templates_last_updated: 1.day.ago)
      said = []
      allow(Rails.logger).to receive(:warn) { |line| said << line }

      expect(channel.sync_templates).to be(false)

      expect(kept.call).to eq(old)
      expect(channel.reload.message_templates_last_updated).to be_within(1.minute).of(Time.current)
      expect(said).to contain_exactly(a_string_including("inbox #{channel.inbox.id}"))
      expect(said.first).not_to include(WhatsappTemplateStubs::TOKEN)
    end
  end

  it 'keeps the statuses when only the reasons cannot be read' do
    stub_template_list([meta_template(3, status: 'REJECTED')])
    stub_request(:get, WhatsappTemplateStubs::LISTED).with(query: hash_including(status: 'REJECTED')).to_return(status: 500)

    expect(channel.sync_templates).to be(true)
    expect(kept.call).to eq([meta_template(3, status: 'REJECTED')])
  end

  it 'does not write over a template made while Meta was being read' do
    made = [*old, meta_template(3)]
    stub_request(:get, WhatsappTemplateStubs::FIRST_PAGE).to_return do
      Channel::Whatsapp.find(channel.id).update_columns(message_templates: made)
      { status: 200, body: { data: old }.to_json }
    end

    channel.sync_templates
    expect(kept.call).to eq(made)
  end

  describe 'a number moved to another business account' do
    before { channel.define_singleton_method(:validate_provider_config) { nil } }

    it 'loses the old templates in the same save and has the new ones read' do
      expect { channel.update!(provider_config: channel.provider_config.merge('business_account_id' => '999')) }
        .to have_enqueued_job(Channels::Whatsapp::TemplatesSyncJob).with(channel).once
      expect(kept.call).to eq([])

      # Nothing more with the next save.
      expect { channel.update!(provider_config: channel.provider_config.merge('api_key' => 'another')) }
        .not_to have_enqueued_job(Channels::Whatsapp::TemplatesSyncJob)
    end

    it 'has them read when another save follows in the same transaction' do
      expect do
        Channel::Whatsapp.transaction do
          channel.provider_config['business_account_id'] = '999'
          channel.save!
          channel.update!(phone_number: '+15550001122')
        end
      end.to have_enqueued_job(Channels::Whatsapp::TemplatesSyncJob).with(channel).once
    end

    it 'keeps the list when anything else changes' do
      expect { channel.update!(provider_config: channel.provider_config.merge('api_key' => 'another'), phone_number: '+15550001122') }
        .not_to have_enqueued_job(Channels::Whatsapp::TemplatesSyncJob)
      expect(kept.call).to eq(old)
    end
  end
end
