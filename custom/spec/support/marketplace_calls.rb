# frozen_string_literal: true

# What Inclamo::Marketplaces::Budget and the lock of a reading keep between
# calls outlives an example: each begins without it.
RSpec.shared_context 'with no marketplace calls counted' do
  def forget_marketplace_calls
    Redis::Alfred.with { |redis| redis.scan_each(match: 'inclamo:marketplace:*').to_a.each { |key| redis.del(key) } }
  end

  before { forget_marketplace_calls }
end
