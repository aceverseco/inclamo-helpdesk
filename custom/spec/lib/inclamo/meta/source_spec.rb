# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

RSpec.describe Inclamo::Meta::Source do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent]) }

  before { Current.account = account }
  after { Current.reset }

  def ids(user)
    described_class.visible_to(User.find(user.id)).map(&:id)
  end

  it 'names a Page and the Instagram account linked to it, both of the inbox of the Page' do
    sources = described_class.visible_to(agent)

    expect(sources.map(&:id)).to eq(["facebook:#{MetaStubs::PAGE_ID}", "instagram:#{MetaStubs::INSTAGRAM_ID}"])
    expect(sources.map { |source| [source.inbox.id, source.name, source.token] }.uniq).to eq([[inbox.id, 'Example Boots', MetaStubs::PAGE_TOKEN]])
  end

  it 'calls an Instagram account by the name Meta gave with its comments, in the account that has them' do
    set_up_comments(inbox)
    set_up_comments(create_page_inbox(create(:account), instagram_id: MetaStubs::INSTAGRAM_ID), network: 'instagram', username: 'another.name')
    names = -> { described_class.visible_to(agent).map(&:name) }
    setup = set_up_comments(inbox, network: 'instagram')
    expect(names.call).to eq(['Example Boots', 'Example Boots'])

    setup.update!(username: 'example.boots')
    expect(names.call).to eq(['Example Boots', 'example.boots'])
  end

  it 'names a Page without Instagram alone' do
    inbox.channel.update!(instagram_id: nil)

    expect(ids(agent)).to eq(["facebook:#{MetaStubs::PAGE_ID}"])
  end

  it 'shows an agent only the inboxes they are a member of, and an administrator all' do
    other = create_page_inbox(account, page_id: '100000000000002', name: 'Example Sandals')

    expect(ids(agent)).not_to include('facebook:100000000000002')
    expect(ids(administrator)).to include("facebook:#{MetaStubs::PAGE_ID}", 'facebook:100000000000002')

    create(:inbox_member, inbox: other, user: agent)
    expect(ids(agent)).to include('facebook:100000000000002')
  end

  it 'leaves out other channels and other accounts' do
    create(:inbox, account: account)
    create_page_inbox(create(:account), page_id: '100000000000003')

    expect(ids(administrator)).to eq(["facebook:#{MetaStubs::PAGE_ID}", "instagram:#{MetaStubs::INSTAGRAM_ID}"])
  end

  it 'gives an Instagram account two Pages name to the one connected last' do
    later = create_page_inbox(account, page_id: '100000000000002', instagram_id: MetaStubs::INSTAGRAM_ID)

    instagram = described_class.visible_to(administrator).select { |source| source.network == 'instagram' }

    expect(instagram.map { |source| source.inbox.id }).to eq([later.id])
  end

  it 'sees a membership withdrawn by another process during the request' do
    InboxMember.cache do
      expect(described_class.visible_to(agent)).not_to be_empty
      # Past Rails, which would empty the query cache: another process does not.
      ApplicationRecord.connection.raw_connection.exec("DELETE FROM inbox_members WHERE user_id = #{agent.id}")

      expect(described_class.visible_now_to(agent)).to eq([])
    end
  end

  it 'shows nothing to a member removed from the account, whose inbox memberships are removed later' do
    AccountUser.where(user: agent).delete_all

    expect(InboxMember.where(user: agent)).to exist
    expect(described_class.visible_now_to(agent)).to eq([])
  end
end
