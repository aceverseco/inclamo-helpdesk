# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')
require Rails.root.join('custom/spec/support/site_pages')
require Rails.root.join('custom/spec/support/pages_without_scripts')

# The chat of a website account opened by its own link (capability
# website-account-agent-connection): the visitor is found again in the same
# browser, and a chat in a site's frame is as it was.
RSpec.describe 'A chat opened by its link', type: :request do
  include_context 'with app provisioning'
  include_context 'with pages without scripts'
  include SitePages

  let(:channel) { account_with_site(website_url: nil).inboxes.sole.channel }

  # Opens the widget's page as a browser does for `as`; the visitor it is given.
  def open_chat(as: 'document', of: channel, **params)
    get '/widget', params: { website_token: of.website_token, **params }, headers: { 'Sec-Fetch-Dest' => as }.compact
    expect(response).to have_http_status(:ok)
    token = response.body[/window\.authToken = '([^']+)'/, 1]
    Widget::TokenService.new(token: token).decode_token.fetch(:source_id)
  end

  def cookie_line
    Array(response.headers['Set-Cookie']).flat_map { |lines| lines.split("\n") }.find { |line| line.start_with?('inclamo_chat_') }
  end

  it 'has the same visitor each time, and nobody else\'s' do
    first = open_chat

    expect { expect([open_chat, open_chat]).to eq([first, first]) }.not_to change(ContactInbox, :count)
    reset!
    expect(open_chat).not_to eq(first)
  end

  it 'keeps the visitor for the chat\'s page alone, as long as the token lives, and out of reach of scripts' do
    freeze_time do
      host! 'helpdesk.example.test'
      https!
      open_chat

      name, *rules = cookie_line.split('; ')
      expect(name).to start_with("inclamo_chat_#{channel.website_token}=")
      expect(rules.map(&:downcase))
        .to contain_exactly('path=/widget', 'httponly', 'samesite=lax', 'secure', "expires=#{180.days.from_now.httpdate}".downcase)
    end
  end

  it 'has a visitor for each chat' do
    other = create(:channel_widget, account: channel.account)
    first = open_chat
    second = open_chat(of: other)

    expect([open_chat, open_chat(of: other)]).to eq([first, second])
  end

  it 'gives a new visitor to one whose token ran out or whose contact is gone, and keeps that one' do
    first = open_chat
    second = nil
    travel_to(181.days.from_now) { expect(second = open_chat).not_to eq(first) }
    travel_to(182.days.from_now) { expect(open_chat).to eq(second) }

    ContactInbox.find_by!(source_id: second).contact.destroy!
    travel_to(183.days.from_now) { expect([open_chat, open_chat].uniq.sole).not_to eq(second) }
  end

  it 'neither sets nor reads the cookie in a frame, nor for a browser that does not say where it opens the page' do
    ['iframe', 'empty', nil].each do |place|
      open_chat(as: place)
      expect(cookie_line).to be_nil
    end

    first = open_chat
    ['iframe', 'empty', nil].each do |place|
      expect(open_chat(as: place)).not_to eq(first)
      expect(cookie_line).to be_nil
    end
    expect(open_chat).to eq(first)
  end

  it 'leaves an address that names its visitor as it is' do
    first = open_chat
    other = create(:contact_inbox, contact: create(:contact, account: channel.account), inbox: channel.inbox)
    token = Widget::TokenService.new(payload: { source_id: other.source_id, inbox_id: other.inbox_id }).generate_token

    expect(open_chat(cw_conversation: token)).to eq(other.source_id)
    expect(cookie_line).to be_nil
    expect(open_chat).to eq(first)
  end

  it 'is Chatwoot\'s for an account that is no website\'s' do
    plain = create(:channel_widget)

    expect(open_chat(of: plain)).not_to eq(open_chat(of: plain))
    expect(cookie_line).to be_nil
  end
end
