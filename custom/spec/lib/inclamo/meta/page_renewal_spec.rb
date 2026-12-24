# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

# A login replaces the access of a connected Page only when it can do
# everything that access can.
RSpec.describe Inclamo::Meta::PageRenewal do
  let(:account) { create(:account) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:channel) { inbox.channel }
  let(:before_comments) { MetaAccessStubs::MESSAGING_PERMISSIONS }
  let(:tokens) { %i[page_access_token user_access_token instagram_id] }
  # As the database has them, down to the cipher text.
  let(:stored) { -> { Channel::FacebookPage.connection.select_rows("SELECT * FROM channel_facebook_pages WHERE id = #{channel.id}") } }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants(scopes: before_comments)
  end

  def renew(login = MetaAccessStubs::LOGIN, deadline: Inclamo::Meta::Deadline.new(10), &last_word)
    described_class.new(channel, login, deadline: deadline).call(&last_word || proc {})
  end

  # The refusal of the login, or Meta's error; nothing may have been written.
  def refusal(...)
    before = stored.call
    renew(...)
    raise 'the login was taken'
  rescue described_class::Refused, Inclamo::Meta::Error => e
    expect(stored.call).to eq(before)
    e
  end

  def without(*permissions)
    MetaAccessStubs::ALL_PERMISSIONS - permissions
  end

  it 'takes a login that can do more, for the Page and for its Instagram account' do
    stub_login

    renew

    expect(channel.reload.slice(*tokens).values).to eq([MetaAccessStubs::NEW_TOKEN, MetaAccessStubs::USER_TOKEN, MetaStubs::INSTAGRAM_ID])
    exchanged = a_request(:get, "#{MetaStubs::GRAPH}/oauth/access_token").with(
      query: { grant_type: 'fb_exchange_token', client_id: MetaAccessStubs::APP_ID, client_secret: MetaAccessStubs::APP_SECRET,
               fb_exchange_token: MetaAccessStubs::LOGIN }
    )
    expect(exchanged).to have_been_made.once
    expect(a_request(:get, %r{/me/accounts\?}).with(headers: { 'Authorization' => "Bearer #{MetaAccessStubs::USER_TOKEN}" })).to have_been_made.once
  end

  it "replaces another Page's token, whatever that one may do" do
    stub_grants(answer: token_answer(profile_id: '100000000000002'))
    stub_login(scopes: before_comments)

    renew

    expect(channel.reload.page_access_token).to eq(MetaAccessStubs::NEW_TOKEN)
  end

  it 'takes one that can do the same, declined comments and all' do
    stub_login(scopes: before_comments)

    renew

    expect(channel.reload.page_access_token).to eq(MetaAccessStubs::NEW_TOKEN)
  end

  it "ends Chatwoot's warning, and remembers what the login allows" do
    channel.prompt_reauthorization!
    stub_login

    renew

    expect(channel).not_to be_reauthorization_required
    expect(Inclamo::Meta::GrantsReader.read([channel]).values.sole).to be_holds('pages_manage_engagement', [MetaStubs::PAGE_ID])
    expect(grants_calls(MetaAccessStubs::NEW_TOKEN)).to have_been_made.once
  end

  describe 'a login that can do less' do
    it 'is refused and names what it lacks, while the stored access stays byte for byte' do
      [%w[instagram_manage_messages], %w[pages_messaging instagram_basic]].each do |lost|
        stub_login(scopes: without(*lost))
        expect(refusal).to have_attributes(code: :fewer_permissions, lost: match_array(lost))
      end

      stub_login(targets: { 'instagram_manage_messages' => ['17840000000000009'], 'pages_show_list' => ['1'] })
      expect(refusal).to have_attributes(code: :fewer_permissions, lost: contain_exactly('instagram_manage_messages', 'pages_show_list'))
    end

    it 'is refused also when what it lacks is for comments' do
      stub_grants
      stub_login(scopes: before_comments)

      expect(refusal).to have_attributes(code: :fewer_permissions, lost: match_array(MetaAccessStubs::COMMENT_PERMISSIONS))
    end

    it 'keeps the warning of an access that has already failed' do
      channel.prompt_reauthorization!
      stub_login(scopes: without('pages_read_engagement'))

      refusal

      expect(channel).to be_reauthorization_required
    end

    # Its ids are of businesses: which ones says nothing of the Page.
    it 'is not one whose businesses are others' do
      stub_grants(scopes: before_comments)
      stub_login(targets: { 'business_management' => ['500000000000002'] })

      expect { renew }.to change { channel.reload.page_access_token }.to(MetaAccessStubs::NEW_TOKEN)
    end
  end

  describe 'a stored access that is dead' do
    before { stub_grants(answer: meta_fixture('page_token_dead')) }

    it 'is replaced by a login that can at least answer private messages' do
      stub_login(scopes: %w[pages_messaging pages_show_list])

      expect { renew }.to change { channel.reload.page_access_token }.to(MetaAccessStubs::NEW_TOKEN)
    end

    it 'stays when the login cannot even do that' do
      stub_login(scopes: without('pages_messaging'))

      expect(refusal).to have_attributes(code: :fewer_permissions, lost: ['pages_messaging'])
    end
  end

  describe 'the Page in the list of the person' do
    it 'is found on a later page of it' do
      other = { id: '100000000000007', access_token: 'token-of-another-page' }
      stub_login(pages: { data: [other], paging: meta_paging('MORE') })
      stub_meta('me/accounts', { data: [], paging: meta_paging('LAST') }, after: 'MORE')
      stub_meta('me/accounts', meta_fixture('login_pages'), after: 'LAST')

      expect { renew }.to change { channel.reload.page_access_token }.to(MetaAccessStubs::NEW_TOKEN)
    end

    it 'is missing when the person does not manage it or left it out' do
      [[], [{ id: '100000000000007', access_token: 'token-of-another-page' }], [{ id: MetaStubs::PAGE_ID }]].each do |pages|
        stub_login(pages: { data: pages })
        expect(refusal).to have_attributes(code: :page_not_offered, lost: nil)
      end

      stub_login(answer: meta_fixture('page_token_dead'))
      expect(refusal).to have_attributes(code: :page_not_offered)
    end

    it 'is not looked for without end when Meta names the same page as the next one' do
      stub_login(pages: { data: [], paging: meta_paging('SAME') })
      stub_meta('me/accounts', { data: [], paging: meta_paging('SAME') }, after: 'SAME')

      expect(refusal).to have_attributes(code: :page_not_offered)
      expect(a_request(:get, %r{/me/accounts\?})).to have_been_made.twice
    end
  end

  describe 'a login Meta does not accept' do
    it 'is refused when it is exchanged, or when it lists the Pages' do
      stub_login
      exchange = %r{/oauth/access_token\?}
      [[190, 463], [100, nil]].each do |code, subcode|
        stub_request(:get, exchange).to_return(status: 400, body: meta_error(code, subcode: subcode).to_json)
        expect(refusal).to have_attributes(code: :login_refused)
      end

      stub_login
      stub_meta_error('me/accounts', 190)
      expect(refusal).to have_attributes(code: :login_refused)
    end

    it 'is refused without asking when it is no token' do
      [nil, '', "a\r\nb", 'a' * 2001, 5, ['token']].each { |login| expect(refusal(login)).to have_attributes(code: :login_refused) }

      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end
  end

  describe 'when Meta does not say' do
    it 'changes nothing, whichever call it is, and blames no login for it' do
      {
        %r{/oauth/access_token\?} => [500, meta_error(2)], %r{/me/accounts\?} => [403, meta_error(4)],
        %r{/debug_token\?input_token=#{MetaStubs::PAGE_TOKEN}} => [401, meta_error(190)],
        %r{/debug_token\?input_token=#{MetaAccessStubs::NEW_TOKEN}} => [500, meta_error(1)]
      }.each do |address, (status, answer)|
        stub_grants(scopes: before_comments)
        stub_login
        stub_request(:get, address).to_return(status: status, body: answer.to_json)

        expect(refusal).to be_a(Inclamo::Meta::Error)
      end
    end

    # What Meta answers when the installation's own secret is wrong.
    it 'blames no login for a wrong secret of the app' do
      stub_login
      stub_request(:get, %r{/oauth/access_token\?}).to_return(status: 400, body: meta_error(1).to_json)

      expect(refusal).to be_a(Inclamo::Meta::Error)
    end

    it 'gives up when the time has passed' do
      expect(refusal(deadline: Inclamo::Meta::Deadline.new(0))).to have_attributes(status: 'unavailable')
    end
  end

  describe 'the Instagram account' do
    let(:relinked) do
      meta_fixture('login_pages').tap { |pages| pages['data'].last['instagram_business_account'] = { 'id' => '17840000000000002' } }
    end
    let(:unlinked) { meta_fixture('login_pages').tap { |pages| pages['data'].last.delete('instagram_business_account') } }

    it 'is the one linked now, and what the stored access could do for the former one is not missed' do
      set_up_comments(inbox, network: 'instagram')
      stub_subscription
      stub_grants(targets: { 'instagram_manage_messages' => [MetaStubs::INSTAGRAM_ID], 'instagram_basic' => [MetaStubs::INSTAGRAM_ID] })
      stub_login(pages: relinked, scopes: without('instagram_manage_messages'))

      renew

      expect(channel.reload.instagram_id).to eq('17840000000000002')
      expect(Inclamo::MetaCommentSource.sole.source_id).to eq(MetaStubs::INSTAGRAM_ID)
    end

    it 'has to be allowed what the former one was, when the stored access was not bound to that one' do
      stub_login(pages: relinked, targets: { 'instagram_manage_messages' => [MetaStubs::INSTAGRAM_ID] })

      expect(refusal).to have_attributes(code: :fewer_permissions, lost: ['instagram_manage_messages'])
    end

    it 'stays known when Meta does not name it, and its permissions still count' do
      stub_login(pages: unlinked, scopes: without('instagram_basic'))
      expect(refusal).to have_attributes(code: :fewer_permissions, lost: ['instagram_basic'])

      stub_login(pages: unlinked)
      expect { renew }.not_to(change { channel.reload.instagram_id })
      expect(channel.page_access_token).to eq(MetaAccessStubs::NEW_TOKEN)
    end

    it 'has permissions that nobody misses where there is none' do
      channel.update!(instagram_id: nil)
      stub_login(pages: unlinked, scopes: without('instagram_basic', 'instagram_manage_messages', 'instagram_manage_comments'))

      expect { renew }.to change { channel.reload.page_access_token }.to(MetaAccessStubs::NEW_TOKEN)
      expect(channel.instagram_id).to be_nil
    end
  end

  describe 'someone else at the same time' do
    it "is compared with: the other's login came first and can do more" do
      stub_grants('token-of-the-other')
      stub_login(scopes: before_comments)
      asked = 0
      renewed = lambda do
        asked += 1
        Channel::FacebookPage.find(channel.id).update!(page_access_token: 'token-of-the-other') if asked == 1
      end

      expect { renew(&renewed) }.to raise_error(described_class::Refused) { |e| expect(e.lost).to match_array(MetaAccessStubs::COMMENT_PERMISSIONS) }

      expect(channel.reload.page_access_token).to eq('token-of-the-other')
    end

    it 'is asked for a last word after every check and before any write' do
      stub_login
      before = stored.call

      expect { renew { raise 'no longer an administrator' } }.to raise_error('no longer an administrator')

      expect(stored.call).to eq(before)
      expect(grants_calls(MetaAccessStubs::NEW_TOKEN)).to have_been_made.once
    end
  end

  describe 'what is set up' do
    it 'stays as it was, and Facebook sends the comments again' do
      setup = set_up_comments(inbox, subscription_status: 'failed', subscription_problem: 'reconnect')
      saved = setup.reload.attributes.slice('modes', 'activated_at', 'activated_by_id', 'source_id', 'inbox_id', 'created_at')
      page = stub_subscription
      stub_login

      renew

      expect(setup.reload.attributes).to include(saved)
      expect(setup).to have_attributes(subscription_status: 'active', subscription_problem: nil)
      expect(page.fields).to match_array([*MetaAccessStubs::MESSAGES, 'feed'])
      expect(a_request(:post, subscribed_apps).with(headers: { 'Authorization' => "Bearer #{MetaAccessStubs::NEW_TOKEN}" })).to have_been_made.once
    end

    it 'takes the login also when Facebook refuses the subscription' do
      setup = set_up_comments(inbox)
      channel.prompt_reauthorization!
      stub_request(:any, subscribed_apps).to_return(status: 500, body: meta_error(2).to_json)
      stub_login

      renew

      expect(channel.reload.page_access_token).to eq(MetaAccessStubs::NEW_TOKEN)
      expect(channel).not_to be_reauthorization_required
      expect(setup.reload.subscription_status).to eq('failed')
    end

    it 'is nothing: the subscription is left alone' do
      stub_login

      renew

      expect(a_request(:any, subscribed_apps)).not_to have_been_made
    end
  end
end
