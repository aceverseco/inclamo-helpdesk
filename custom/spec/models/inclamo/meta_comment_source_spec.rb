# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

RSpec.describe Inclamo::MetaCommentSource do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:source) { Inclamo::Meta::Source.of(inbox).first }
  let(:modes) { Inclamo::Meta::Comments.modes('product_question' => 'automatic', 'link_request' => 'draft') }

  it 'starts a source once, at the time of the server' do
    user = create(:user, account: account)

    freeze_time do
      started = described_class.start(account, source, modes: modes, user: user)

      expect(started.reload).to have_attributes(source: source.id, inbox: inbox, modes: modes, activated_at: Time.current, activated_by: user,
                                                subscription_status: 'pending', subscription_problem: nil, subscription_checked_at: nil)
    end
    expect(described_class.start(account, source, modes: modes, user: nil)).to be_nil
    expect(described_class.sole.activated_by).to eq(user)
  end

  it 'holds what happens to every kind of comment, and nothing else' do
    setup = set_up_comments(inbox)

    [nil, {}, 'draft', modes.except('spam'), modes.merge('complaint' => 'automatic'), modes.merge('praise' => 'staff')].each do |wrong|
      expect(setup.tap { |one| one.modes = wrong }).not_to be_valid
    end
    expect(setup.tap { |one| one.modes = modes }).to be_valid
  end

  it 'is found by the Page of its inbox, in whichever account, for Instagram too' do
    page = set_up_comments(inbox)
    instagram = set_up_comments(inbox, network: 'instagram')
    elsewhere = set_up_comments(create_page_inbox(create(:account)))
    set_up_comments(create_page_inbox(account, page_id: '100000000000002'))

    expect(described_class.of_page(MetaStubs::PAGE_ID)).to contain_exactly(page, instagram, elsewhere)
  end

  it 'goes with its inbox, and stays when only the person who made it goes' do
    allow(Facebook::Messenger::Subscriptions).to receive(:unsubscribe)
    user = create(:user, account: account)
    setup = set_up_comments(inbox, activated_by: user)

    described_class.connection.execute("DELETE FROM account_users WHERE user_id = #{user.id}")
    described_class.connection.execute("DELETE FROM users WHERE id = #{user.id}")
    expect(setup.reload.activated_by_id).to be_nil

    inbox.destroy!
    expect(described_class.count).to eq(0)
  end
end
