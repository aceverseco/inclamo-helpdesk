# frozen_string_literal: true

require 'rails_helper'

# The inboxes offered for a new conversation with a contact
# (Custom::Contacts::ContactableInboxesService).
RSpec.describe Contacts::ContactableInboxesService do
  let(:account) { create(:account) }
  let(:contact) { create(:contact, account: account) }
  let!(:marketplace) { create(:inclamo_marketplace_connection, :with_inbox, account: account) }
  let!(:tiktok) { create(:inclamo_tiktok_shop_connection, :with_inbox, account: account) }
  let!(:plain) { create(:channel_api, account: account).inbox }

  def offered
    described_class.new(contact: contact).get.pluck(:inbox)
  end

  it "leaves a marketplace's inbox out, and offers TikTok Shop's and a plain API inbox as before" do
    expect(offered).to contain_exactly(tiktok.inbox, plain)
  end

  it 'leaves it out for a buyer who wrote there, and once the shop is disconnected' do
    create(:contact_inbox, contact: contact, inbox: marketplace.inbox)
    expect(offered).not_to include(marketplace.inbox)

    marketplace.disconnect!
    expect(offered).not_to include(marketplace.inbox)
  end
end
