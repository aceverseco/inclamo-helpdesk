# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The Pages and Instagram accounts with comments: who sees them, and the
# administrator's switch and check (capability social-comments).
RSpec.describe 'The accounts of the Comments section' do
  include MetaCommentsStubs

  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:schema) { YAML.load_file(Rails.root.join('custom/swagger/inclamo.yml')).dig('components', 'schemas', 'CommentAccount', 'properties').keys }
  let!(:inbox) { connect_page(account).tap { |inbox| set_up_everything(inbox) } }
  let(:record) { Inclamo::CommentAccount.find_by!(platform: 'facebook') }

  around { |example| with_comments_on { example.run } }

  before do
    stub_instagram_name
    Inclamo::Comments::Connections.sync_inbox(inbox)
  end

  def call(verb, path, user: administrator, **params)
    public_send(verb, "/api/v1/accounts/#{account.id}/inclamo/comments/accounts#{path}", headers: user.create_new_auth_token, params: params, as: :json)
    response.parsed_body
  end

  it 'answer what the account may use, and each account with its state, without a token' do
    create(:inclamo_comment_account, :with_inbox)

    body = call(:get, '')

    expect(response).to have_http_status(:ok)
    expect(body).to include('platforms' => %w[facebook instagram], 'connectable' => [])
    expect(body['accounts'].map { |one| one.slice('platform', 'name', 'receiving', 'direct_inbox_id') }).to eq(
      [{ 'platform' => 'facebook', 'name' => 'Example Store', 'receiving' => true, 'direct_inbox_id' => inbox.id },
       { 'platform' => 'instagram', 'name' => 'example.store', 'receiving' => true, 'direct_inbox_id' => inbox.id }]
    )
    expect(body['accounts'].flat_map(&:keys).uniq - schema).to eq([])
    expect(response.body).not_to include(MetaCommentsStubs::PAGE_TOKEN)
  end

  it "answer a member only the accounts of their own inboxes" do
    expect(call(:get, '', user: agent)['accounts']).to eq([])

    record.inbox.add_members([agent.id])
    expect(call(:get, '', user: User.find(agent.id))['accounts'].pluck('id')).to eq([record.id])
  end

  it 'say why and since when an account stopped' do
    travel_to(Time.zone.local(2026, 12, 20, 10)) { inbox.destroy! }

    expect(call(:get, '')['accounts']).to all(include('receiving' => false, 'stopped_reason' => 'inbox_deleted', 'unread_since' => '2026-12-20T10:00:00.000Z'))
  end

  it 'are turned off and on by an administrator' do
    expect(call(:patch, "/#{record.id}", enabled: false)).to include('id' => record.id, 'enabled' => false, 'receiving' => false)
    expect(call(:patch, "/#{record.id}", enabled: true)).to include('enabled' => true, 'receiving' => true, 'subscription' => 'subscribed')
  end

  it 'refuse a change that does not say on or off' do
    [{}, { enabled: 'maybe' }, { enabled: nil }].each do |params|
      expect(call(:patch, "/#{record.id}", **params)).to eq('error' => 'switch_missing', 'message' => I18n.t('inclamo.comments.errors.switch_missing'))
      expect(response).to have_http_status(:unprocessable_entity)
    end
    expect(record.reload).to be_enabled
  end

  it "tell what is wrong with the Page's subscription, which its setup keeps, and have it seen to when an administrator asks" do
    { 'permission' => 'permission_missing', 'rate_limited' => 'platform_busy', 'unavailable' => 'platform_unreachable' }.each do |problem, code|
      record.setup.update!(subscription_status: 'failed', subscription_problem: problem)
      # The comments are read all the same.
      expect(call(:get, '')['accounts'].first).to include('subscription' => 'refused', 'subscription_error' => code, 'receiving' => true, 'unread_since' => nil)
    end

    expect { call(:post, "/#{record.id}/recheck") }.to have_enqueued_job(Inclamo::Meta::SubscriptionJob).with(MetaCommentsStubs::PAGE_ID)
    expect(response).to have_http_status(:ok)
  end

  it 'are changed by administrators of the same account only' do
    other = create(:inclamo_comment_account, :with_inbox)

    [[:patch, "/#{record.id}"], [:post, "/#{record.id}/recheck"]].each do |verb, path|
      expect(call(verb, path, user: agent, enabled: false)['error']).to eq('forbidden')
      expect(response).to have_http_status(:forbidden)
    end
    [[:patch, "/#{other.id}"], [:post, "/#{other.id}/recheck"]].each do |verb, path|
      call(verb, path, enabled: false)
      expect(response).to have_http_status(:not_found)
    end
    expect([record.reload.enabled, other.reload.enabled]).to eq([true, true])
  end
end
