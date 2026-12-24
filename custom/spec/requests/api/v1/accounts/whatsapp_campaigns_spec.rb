# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_connection_stubs')

# Campaigns over WhatsApp are closed unless the operator names the account.
RSpec.describe 'Campaigns over WhatsApp', type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:label) { create(:label, account: account) }
  let(:closed) { I18n.t('inclamo.whatsapp_cloud.campaigns.closed') }
  let(:whatsapp) do
    stub_whatsapp_meta
    create_connected_number(account).inbox
  end
  let(:website) { create(:inbox, account: account, channel: create(:channel_widget, account: account)) }

  before { account.enable_features!(:campaigns) }

  def offering(accounts, &)
    with_modified_env(INCLAMO_WHATSAPP_CAMPAIGN_ACCOUNTS: accounts, &)
  end

  def ask(method, path, params = {})
    process(method, "/api/v1/accounts/#{account.id}/#{path}", params: params, headers: administrator.create_new_auth_token, as: :json)
    response.body.present? ? response.parsed_body : nil
  end

  def make(inbox, **given)
    ask(:post, 'campaigns', campaign: { title: 'Autumn', message: 'Hello', inbox_id: inbox.id, scheduled_at: 1.minute.ago,
                                        audience: [{ type: 'Label', id: label.id }],
                                        template_params: { name: 'order_update', language: 'en_US' }, **given })
  end

  # One made while the account was named.
  def earlier_campaign
    offering('*') { create(:campaign, account: account, inbox: whatsapp, audience: [{ type: 'Label', id: label.id }], scheduled_at: 1.minute.ago) }
  end

  it 'cannot be made by default, nor in an account that is not on the list' do
    [nil, '', ' ', '0', "1#{account.id}"].each do |accounts|
      offering(accounts) { expect(make(whatsapp)['message']).to include(closed) }
      expect(response).to have_http_status(:unprocessable_entity)
    end
    expect(account.campaigns).to be_empty
  end

  it 'can be made and changed in an account the operator named' do
    ["0, #{account.id}", '*'].each do |accounts|
      offering(accounts) do
        made = make(whatsapp, scheduled_at: 1.day.from_now)
        expect(response).to have_http_status(:ok)
        expect(ask(:patch, "campaigns/#{made['id']}", campaign: { title: 'Winter' })['title']).to eq('Winter')
      end
    end
  end

  it 'cannot be changed once the account is closed, but can be seen and deleted' do
    id = earlier_campaign.display_id

    expect(ask(:patch, "campaigns/#{id}", campaign: { title: 'Winter' })['message']).to include(closed)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(ask(:get, 'campaigns').pluck('id')).to eq([id])
    ask(:delete, "campaigns/#{id}")
    expect(response).to have_http_status(:ok)
    expect(account.campaigns).to be_empty
  end

  it 'are not sent when their time comes in a closed account, and are in a named one' do
    campaign = earlier_campaign
    trigger = -> { perform_enqueued_jobs(only: Campaigns::TriggerOneoffCampaignJob) { TriggerScheduledItemsJob.perform_now } }

    expect(&trigger).not_to have_enqueued_job(Campaigns::SendWhatsappBatchJob)
    expect(campaign.reload).to be_active

    offering(account.id.to_s) { expect(&trigger).to have_enqueued_job(Campaigns::SendWhatsappBatchJob).with(campaign) }
    expect(campaign.reload).to be_processing
  end

  it 'finish when the account is closed while they are being sent' do
    campaign = earlier_campaign
    offering('*') { campaign.trigger! }

    Campaigns::SendWhatsappBatchJob.perform_now(campaign)
    expect(campaign.reload).to be_completed
  end

  it 'leave the campaigns of live chat alone, which cannot be turned into one' do
    made = make(website, trigger_rules: { url: 'https://example.com' })
    expect(response).to have_http_status(:ok)
    expect(ask(:patch, "campaigns/#{made['id']}", campaign: { title: 'Winter' })['title']).to eq('Winter')

    expect(ask(:patch, "campaigns/#{made['id']}", campaign: { inbox_id: whatsapp.id })['message']).to include(closed)
  end

  it "are named to the dashboard only on the page of an account that has them, beside the installation's other settings" do
    said = lambda do |path|
      controller = DashboardController.new
      controller.request = ActionDispatch::TestRequest.create('PATH_INFO' => path)
      controller.send(:set_global_config)
      controller.instance_variable_get(:@global_config).to_h.stringify_keys
    end
    own = "/app/accounts/#{account.id}"

    expect(said.call("#{own}/dashboard")).to include('INCLAMO_WHATSAPP_CAMPAIGNS' => false, 'APP_VERSION' => be_present)
    offering(account.id.to_s) do
      [own, "#{own}/campaigns/whatsapp"].each { |path| expect(said.call(path)['INCLAMO_WHATSAPP_CAMPAIGNS']).to be(true) }
      ["#{own}0/dashboard", '/app', '/app/login', "/app/x#{own}"].each { |path| expect(said.call(path)['INCLAMO_WHATSAPP_CAMPAIGNS']).to be(false) }
    end
  end
end
