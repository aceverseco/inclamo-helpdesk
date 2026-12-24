# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

RSpec.describe Inclamo::Meta::SubscriptionJob do
  let!(:inbox) { create_page_inbox(create(:account)) }
  let(:asked) { a_request(:get, subscribed_apps) }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  def run
    perform_enqueued_jobs(only: described_class) { described_class.perform_later(MetaStubs::PAGE_ID) }
  end

  it 'asks again, and in the end gives up, when Meta does not answer about a Page nobody set up' do
    stub_request(:get, subscribed_apps).to_timeout

    log = everything_logged { run }

    expect(asked).to have_been_made.times(8)
    expect(log).to include("Meta did not answer about the subscription of Page #{MetaStubs::PAGE_ID}")
  end

  it 'leaves it to the hourly job when a setup records it' do
    set_up_comments(inbox)
    stub_request(:get, subscribed_apps).to_timeout

    run

    expect(asked).to have_been_made.once
  end

  it 'does not ask again after a refusal, nor without a Facebook app' do
    [[401, 190], [400, 100]].each do |status, code|
      stub_request(:get, subscribed_apps).to_return(status: status, body: meta_error(code).to_json)
      run
    end
    expect(asked).to have_been_made.twice

    use_facebook_app(id: nil)
    run
    expect(asked).to have_been_made.twice
  end
end
