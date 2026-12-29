# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/prom_history')

# A message that somebody corrects on Prom keeps the time it was sent at, so no
# list of new messages shows it again: with one list in ten begins a look a day
# back. Every number, name and key is made up.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with a shop on Prom'

  def marks(id = '11_500_buyer', site: 'prom')
    Message.unscoped.where(conversation_id: dialog(id, site: site).conversation_id).order(:created_at, :id).map do |message|
      message.content_attributes['inclamo_edited_on']
    end
  end

  # Until each list has had its turn to reach far back.
  def poll_ten_times
    10.times { poll_again }
  end

  before do
    prom_messages.push(prom_message(1, 3.hours.ago), prom_message(2, 2.hours.ago, room_ident: '12_500_buyer'))
    poll
    prom_asked.clear
  end

  it 'has its new text within ten lists, after others have written, and asks for no dialog alone' do
    prom_messages << prom_message(3, 1.hour.ago, is_sender: true)
    prom_correct(1, 'Size 43?')

    poll_ten_times

    expect(texts).to eq(['Size 43?', 'Text 3'])
    expect(marks).to eq(['Prom.ua', nil])
    expect(texts('12_500_buyer')).to eq(['Text 2'])
    expect(shop.threads.waiting).to be_empty
    expect(calls).to eq(0)
  end

  it 'has it with the next list where it was written a moment ago, and the last text of several' do
    prom_messages << prom_message(3, 1.second.ago)
    poll_again
    prom_correct(3, 'Size 42?')
    poll_again
    expect(texts).to eq(['Text 1', 'Size 42?'])

    prom_correct(3, 'Size 43?')
    poll_again
    expect(texts).to eq(['Text 1', 'Size 43?'])
  end

  it 'is named by its own site' do
    prom_messages << prom_message(4, 2.hours.ago, project: 'biglua')
    prom_messages.push(prom_message(5, 1.hour.ago, project: 'biglua'))
    poll_again
    prom_correct(4, 'Size 43?')

    poll_ten_times

    expect(texts(site: 'bigl')).to eq(['Size 43?', 'Text 5'])
    expect(marks(site: 'bigl')).to eq(['Bigl', nil])
    expect(marks).to eq([nil])
  end

  it 'comes a day later still, and not after that' do
    travel_to(1.day.from_now - 3.hours - 2.minutes)
    prom_messages << prom_message(3, 1.second.ago, room_ident: '12_500_buyer')
    poll
    prom_correct(1, 'Size 43?')
    poll_ten_times
    expect(texts).to eq(['Size 43?'])

    travel_to(3.hours.from_now)
    prom_messages << prom_message(6, 1.second.ago, room_ident: '12_500_buyer')
    poll
    prom_correct(2, 'Size 44?')
    poll_ten_times
    expect(texts('12_500_buyer').first).to eq('Text 2')
  end

  # The messages of the day before are not worth those of now.
  describe 'while Prom does not give the day before' do
    # The list itself goes on from here.
    before do
      prom_messages << prom_message(3, 1.second.ago, room_ident: '12_500_buyer')
      poll_again
    end

    # For the requests of Prom's list that begin earlier than an hour ago and
    # later than `since`.
    def nothing_older(since: 2.days.ago)
      prom_refuses do |query|
        from = ActiveSupport::TimeZone['UTC'].iso8601(query['date_from'])
        { status: 500, body: '' } if query['project'] == 'promua' && from.between?(since, 1.hour.ago)
      end
    end

    # One a reading, for longer than two looks back take to begin.
    def write_on(times = 24)
      times.times do |n|
        prom_messages << prom_message(100 + n, 1.second.from_now, room_ident: '12_500_buyer')
        poll_again
        expect(texts('12_500_buyer').last).to eq("Text #{100 + n}")
      end
    end

    it 'has every new message in its time, and is in no trouble' do
      nothing_older

      write_on

      expect(shop.reload).to have_attributes(status: 'connected', problem: nil)
      expect(shop.feeds.pluck(:failures)).to eq([0, 0])
      expect(shop.threads.waiting).to be_empty
    end

    it 'has them also where it is a page in the middle that does not come, and what came before that is corrected' do
      stub_const('Inclamo::Marketplaces::Adapters::Prom::MESSAGES', 2)
      prom_correct(1, 'Size 43?')
      prom_correct(2, 'Size 44?')
      nothing_older(since: 23.hours.ago)

      write_on

      expect(texts).to eq(['Size 43?'])
      expect(texts('12_500_buyer').first).to eq('Size 44?')
      expect(shop.reload.problem).to be_nil
    end

    it 'has the corrections once Prom gives it again' do
      prom_correct(1, 'Size 43?')
      nothing_older
      poll_ten_times
      expect(texts).to eq(['Text 1'])

      prom_refuses
      poll_ten_times
      expect(texts).to eq(['Size 43?'])
    end
  end

  it 'costs a dialog in which nothing changed neither a request nor a row' do
    poll_ten_times
    written_at = shop.threads.order(:id).pluck(:updated_at)

    poll_ten_times

    expect(shop.threads.order(:id).pluck(:updated_at)).to eq(written_at)
    expect(calls).to eq(0)
  end
end
