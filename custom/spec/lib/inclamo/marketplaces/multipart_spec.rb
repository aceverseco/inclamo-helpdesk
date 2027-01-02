# frozen_string_literal: true

require 'rails_helper'

# The body of a call that carries files.
RSpec.describe Inclamo::Marketplaces::Multipart do
  let(:form) { described_class.new }

  def file(name, content, type = 'application/pdf')
    Struct.new(:name, :content_type, :content) do
      def open
        yield StringIO.new(content)
      end
    end.new(name, type, content)
  end

  def read_back(form)
    body = form.to_s
    Rack::Multipart.parse_multipart({ 'rack.input' => StringIO.new(body), 'CONTENT_TYPE' => form.content_type,
                                      'CONTENT_LENGTH' => body.bytesize.to_s })
  end

  it 'is read back as it was put in, bytes that are no text included' do
    bytes = "%PDF\r\n--inclamo\r\n\x00\xFF".b
    form.field('payload', 'application/json', '{"message":"Ось акт"}').file('scan', file('акт.pdf', bytes))

    payload, scan = read_back(form).values_at('payload', 'scan')

    expect([payload, scan[:filename]].map { |text| text.dup.force_encoding('UTF-8') }).to eq(['{"message":"Ось акт"}', 'акт.pdf'])
    expect([scan[:type], scan[:tempfile].read.b]).to eq(['application/pdf', bytes])
  end

  it 'takes from a name what would end it or begin another header' do
    form.file('scan', file("a\"; name=\"payload\"\r\nX-Other: 1\\", 'x')).file('empty', file(nil, 'y'))

    expect(read_back(form).transform_values { |one| one[:filename] }).to eq('scan' => 'a_; name=_payload___X-Other: 1_', 'empty' => 'file')
  end

  # Before the call begins, so nothing of it has left.
  it 'says of a file that cannot be read what is wrong, whatever our storage says' do
    [ActiveStorage::IntegrityError, ActiveStorage::FileNotFoundError, Errno::ENOENT, Net::ReadTimeout].each do |error|
      broken = file('акт.pdf', 'x')
      broken.define_singleton_method(:open) { raise error, 'акт.pdf' }

      expect { form.file('scan', broken) }.to raise_error(Inclamo::Marketplaces::Error::Refused) { |raised|
        expect(raised).to have_attributes(reason: :file_missing, outcome_unknown?: false, cause: nil)
        expect(raised.message).not_to include('акт')
      }
    end
  end

  it 'has a boundary of its own each time, and shows nothing of what it carries' do
    form.field('payload', 'text/plain', 'Good day')

    expect(form.content_type).not_to eq(described_class.new.content_type)
    expect(form.inspect).to match(/\A#<Inclamo::Marketplaces::Multipart \d+ bytes>\z/)
  end
end
