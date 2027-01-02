# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/website_account_notices')

# The operator's command that has the app told of everything again, once the app
# takes what it did not take before.
RSpec.describe 'inclamo:website_accounts:tell_again' do # rubocop:disable RSpec/DescribeClass
  include_context 'with the app told of website accounts'

  before { travel_to(Time.utc(2026, 12, 29, 10)) }

  after { travel_back }

  # What the command prints on the operator's screen.
  def tell_again
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    name = 'inclamo:website_accounts:tell_again'
    load Rails.root.join('custom/lib/tasks/inclamo_website_accounts.rake') unless Rake::Task.task_defined?(name)
    screen = StringIO.new
    before = $stdout
    $stdout = screen
    Rake::Task[name].tap(&:reenable).invoke
    screen.string
  ensure
    $stdout = before
  end

  # Read and not moved, as the sequence is asked for no number.
  def last_number
    sequence = ActiveRecord::Base.connection.select_value("SELECT pg_get_serial_sequence('accounts', 'id')")
    ActiveRecord::Base.connection.select_rows("SELECT last_value, is_called FROM #{sequence}")
  end

  def run_later
    travel(1.minute)
    run
  end

  it 'has every account said anew with its articles, whatever became of the last time, and moves no number' do
    confirmed, refused, stopped, unread, suspended, unseen = Array.new(6) { website_account }
    suspended.update!(status: :suspended)
    stub_app do |id, body|
      case id
      when refused.id then confirmation(id, 'active', articles: 'refused')
      when stopped.id then refusal(409, 'account_has_merchant')
      when unread.id then confirmation(id, 'active').except(:articles)
      else confirmation(id, body['state'])
      end
    end
    run
    notice_of(unseen).delete
    stub_app
    said.clear
    number = last_number

    expect(tell_again).to eq("6 website accounts are told to the store app again, from the next minute on.\n")
    expect(last_number).to eq(number)
    3.times { run_later }

    active = [confirmed, refused, stopped, unread, unseen].map { |account| [account.id, 'active', []] }
    expect(said.map { |id, body| [id, body['state'], body['articles']] }).to contain_exactly(*active, [suspended.id, 'suspended', nil])
    expect(Inclamo::WebsiteAccountNotices::Status.new.lines)
      .to eq(['Confirmed by the store app as active: 5', 'Confirmed by the store app as suspended: 1', 'Waiting: 0', 'Stopped: 0'])
  end
end
