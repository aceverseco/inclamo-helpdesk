# frozen_string_literal: true

require 'rails_helper'

# What a new person is called, which visitors of the website read.
RSpec.describe Inclamo::Provisioning::PersonName do
  let(:email) { 'olena.k+shop@example.test' }

  it 'is the name that was given, as one line' do
    expect(described_class.of("  Olena\n\tKovalenko\u0000 ", email)).to eq('Olena Kovalenko')
    expect(described_class.of('<b>Olena</b>', email)).to eq('<b>Olena</b>')
    expect(described_class.of('Olena @ Example', email)).to eq('Olena @ Example')
  end

  it 'is the part of the email before the @ when nobody gave one' do
    [nil, '', ' ', "\u00a0", "\u0007", 7, ['Olena'], { name: 'Olena' }].each do |given|
      expect(described_class.of(given, email)).to eq('olena.k+shop')
    end
  end

  it 'is no email, whichever was given for a name' do
    expect(described_class.of('Olena.K@Example.test', email)).to eq('Olena.K')
    expect(described_class.of(' "olena"@example.test ', email)).to eq('"olena"')
  end

  it 'is as long as a user\'s name can be' do
    expect(described_class.of('Я' * 300, email).length).to eq(255)
    expect(build(:user, name: described_class.of('Я' * 300, email))).to be_valid
  end
end
