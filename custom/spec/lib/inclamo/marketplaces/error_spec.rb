# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Marketplaces::Error do
  it 'says of each failure whether the platform may have acted on the request' do
    unknown, known = described_class.constants.map { |name| described_class.const_get(name) }.partition { |error| error.new.outcome_unknown? }

    expect(unknown).to contain_exactly(described_class::Timeout, described_class::Unavailable, described_class::InvalidResponse)
    expect(known).to contain_exactly(described_class::Unauthorized, described_class::Forbidden, described_class::Throttled,
                                     described_class::EgressBlocked, described_class::OverBudget, described_class::MethodOverBudget,
                                     described_class::Unreachable, described_class::NotFound, described_class::ThreadClosed, described_class::Refused)
    expect(unknown + known).to all(be < described_class)
  end
end
