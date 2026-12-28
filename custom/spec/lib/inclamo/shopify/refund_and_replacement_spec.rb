# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/shopify_stubs')

RSpec.describe Inclamo::Shopify::OrderActionRunner, 'refund and replacement' do
  let(:record) { create(:inclamo_shopify_connection) }
  let(:account) { record.account }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:conversation) { create(:conversation, account: account) }
  let(:order) { shopify_fixture('order_details_open')['order'] }
  let(:currency) { order['currencyCode'] }
  let(:total) { order.dig('totalPriceSet', 'shopMoney', 'amount') }
  let(:lines) { order.dig('lineItems', 'nodes') }
  let(:runner) { described_class.new(account: account, account_user: AccountUser.find_by(account: account, user: admin), conversation: conversation) }

  before do
    Inclamo::Shopify::OrderReader.forget!(account.id)
    stub_shopify(:order_details, data: { order: order })
  end

  # Requests of one mutation; with a block, only those whose variables it accepts.
  def mutation_requests(name)
    a_request(:post, shopify_graphql_url).with do |request|
      body = JSON.parse(request.body)
      body['query'].match?(/^mutation #{name}\b/) && (!block_given? || yield(body['variables']))
    end
  end

  def notes
    conversation.messages.where(private: true).pluck(:content)
  end

  describe 'refund' do
    def stub_suggestion(amount: total)
      stub_refund_suggestion(order, amount: amount)
    end

    def stub_refund(amount)
      stub_shopify(:refund_create, data: { refundCreate: { refund: { id: 'gid://shopify/Refund/1', totalRefundedSet: { shopMoney: { amount: amount, currencyCode: currency } } }, userErrors: [] } })
    end

    def refund(params, id: 'action-refund-0001')
      runner.perform(action: 'refund', action_id: id, order_id: order['id'], params: params)
    end

    it 'refunds part of an order by amount, once, through the payment the store proposes' do
      stub_suggestion
      stub_refund('20.0')

      result = refund({ 'mode' => 'amount', 'amount' => '20.00' })

      expect(result).to have_attributes(outcome: 'accepted', params: { 'mode' => 'amount', 'amount' => '20.00' })
      expect(result.progress['refunded']).to eq("20.0 #{currency}")
      expect(mutation_requests('refund_create') do |variables|
        variables['key'] == 'action-refund-0001' &&
          variables.dig('input', 'note') == 'Inclamo refund action-refund-0001' &&
          variables.dig('input', 'transactions') == [{ 'parentId' => 'gid://shopify/OrderTransaction/1', 'gateway' => 'manual', 'amount' => '20.0', 'orderId' => order['id'], 'kind' => 'REFUND' }] &&
          !variables['input'].key?('refundLineItems')
      end).to have_been_made.once
      expect(notes).to eq(["Refunded 20.0 #{currency} on order #1001."])
    end

    it 'refuses an amount above what remains refundable, before asking the store for a refund' do
      result = refund({ 'mode' => 'amount', 'amount' => (total.to_d + 1).to_s('F') })

      expect(result).to have_attributes(outcome: 'refused', refusal: 'above_refundable')
      expect(mutation_requests('refund_create')).not_to have_been_made
      expect(notes).to be_empty
    end

    it 'refunds the amount the agent saw, and refuses when it is another one by now' do
      stub_suggestion(amount: '34.0')
      stub_refund('34.0')

      stale = refund({ 'mode' => 'full', 'expected' => { 'amount' => '54.0' } })

      expect(stale).to have_attributes(outcome: 'refused', refusal: 'amount_changed')
      expect(mutation_requests('refund_create')).not_to have_been_made
      expect(refund({ 'mode' => 'full', 'expected' => { 'amount' => '34.00' } }, id: 'action-refund-0002').outcome).to eq('accepted')
      expect(mutation_requests('refund_create')).to have_been_made.once
    end

    it 'refuses an amount that is not a positive number' do
      expect(refund({ 'mode' => 'amount', 'amount' => '-5' }, id: 'action-refund-0002').refusal).to eq('invalid_amount')
      expect(refund({ 'mode' => 'amount', 'amount' => 'ten' }, id: 'action-refund-0003').refusal).to eq('invalid_amount')
    end

    context 'when items are put back in stock' do
      let(:main) { { 'id' => 'gid://shopify/Location/1', 'name' => 'Shop location' } }
      let(:warehouse) { { 'id' => 'gid://shopify/Location/2', 'name' => 'Warehouse' } }
      let(:with_scopes) { record.update!(scopes: record.scopes + %w[read_locations read_merchant_managed_fulfillment_orders]) }

      # Fulfilment orders: each keeps the given units of the given lines at a location.
      def stub_assigned_locations(*kept)
        nodes = kept.map do |location, units|
          { status: 'OPEN', assignedLocation: { name: location['name'], location: { id: location['id'] } },
            lineItems: { nodes: units.map { |line, left| { remainingQuantity: left, lineItem: { id: line['id'] } } } } }
        end
        stub_shopify(:refund_assigned_locations, data: { order: { id: order['id'], fulfillmentOrders: { nodes: nodes } } })
      end

      # The store proposes this location for every returned line it is asked about.
      def stub_return_locations(location)
        stub_request(:post, shopify_graphql_url).with { |request| JSON.parse(request.body)['query'].match?(/^query refund_return_locations\b/) }.to_return do |request|
          asked = JSON.parse(request.body).dig('variables', 'refundLineItems')
          found = asked.map { |item| { lineItem: { id: item['lineItemId'] }, quantity: item['quantity'], restockType: 'RETURN', location: location } }
          { status: 200, body: { data: { order: { id: order['id'], suggestedRefund: { refundLineItems: found } } } }.to_json, headers: ShopifyStubs::JSON_HEADERS }
        end
      end

      def location_requests
        a_request(:post, shopify_graphql_url).with { |request| JSON.parse(request.body)['query'].match?(/^query (refund_assigned_locations|refund_return_locations)\b/) }
      end

      # A refund whose lines are exactly these [kind, quantity, location] triples.
      def restocked(*entries)
        mutation_requests('refund_create') do |variables|
          variables.dig('input', 'refundLineItems').map { |item| [item['restockType'], item['quantity'], item['locationId']] } == entries.map { |kind, units, location| [kind, units, location&.dig('id')] }
        end
      end

      before do
        stub_suggestion
        stub_refund(total)
      end

      it 'sends items that have not shipped back as cancellations at the location that keeps them' do
        with_scopes
        stub_assigned_locations([warehouse, lines.map { |line| [line, 1] }])

        result = refund({ 'mode' => 'full', 'restock' => true, 'notify' => true })

        expect(result.progress['restocked_at']).to eq(['Warehouse'])
        expect(restocked(*lines.map { ['CANCEL', 1, warehouse] })).to have_been_made.once
        expect(mutation_requests('refund_create') { |variables| variables.dig('input', 'notify') == true && variables.dig('input', 'transactions').first['amount'] == total })
          .to have_been_made.once
      end

      it 'refunds without restocking a unit the store names no location for, and says so in the confirmation' do
        with_scopes
        stub_assigned_locations([warehouse, [[lines.first, 1]]])

        preview = runner.refund_preview(order_id: order['id'], params: { 'mode' => 'full', 'restock' => true })
        expect(preview).to include(restocked_items: 1, restock_locations: ['Warehouse'], unplaced_items: lines.size - 1, left_out_items: 0)

        refund({ 'mode' => 'full', 'restock' => true })
        expect(restocked(['CANCEL', 1, warehouse], *lines.drop(1).map { ['NO_RESTOCK', 1, nil] })).to have_been_made.once
      end

      context 'when they have shipped' do
        let(:order) { shopify_fixture('order_details_shipped')['order'] }

        it 'sends them back as returns to the location the store proposes, named in the confirmation' do
          with_scopes
          stub_return_locations(warehouse)

          preview = runner.refund_preview(order_id: order['id'], params: { 'mode' => 'full', 'restock' => true })
          expect(preview).to include(restocked_items: lines.size, restock_locations: ['Warehouse'], left_out_items: 0, missing_scopes: [], unplaced_items: 0)

          expect(refund({ 'mode' => 'full', 'restock' => true }).outcome).to eq('accepted')
          expect(restocked(*lines.map { ['RETURN', 1, warehouse] })).to have_been_made.once
        end

        it 'refunds without restocking a line the store proposes no location for' do
          with_scopes
          stub_shopify(:refund_return_locations, data: { order: { id: order['id'], suggestedRefund: { refundLineItems: [] } } })

          preview = runner.refund_preview(order_id: order['id'], params: { 'mode' => 'full', 'restock' => true })
          expect(preview).to include(restocked_items: 0, unplaced_items: lines.size)

          refund({ 'mode' => 'full', 'restock' => true })
          expect(restocked(*lines.map { ['NO_RESTOCK', 1, nil] })).to have_been_made.once
        end

        it 'does not ask for locations when nothing is to be restocked' do
          with_scopes

          expect(refund({ 'mode' => 'full' }).outcome).to eq('accepted')
          expect(location_requests).not_to have_been_made
          expect(mutation_requests('refund_create') { |variables| variables.dig('input', 'refundLineItems').all? { |item| item['restockType'] == 'NO_RESTOCK' && !item.key?('locationId') } })
            .to have_been_made.once
        end
      end

      context 'when a line has shipped in part' do
        let(:order) do
          shopify_fixture('order_details_open')['order'].tap do |found|
            found['lineItems']['nodes'] = [found['lineItems']['nodes'].first.merge('quantity' => 3, 'refundableQuantity' => 3, 'unfulfilledQuantity' => 1)]
          end
        end

        before do
          with_scopes
          stub_assigned_locations([main, [[lines.first, 1]]])
          stub_return_locations(warehouse)
        end

        it 'sends the unit that has not shipped as a cancellation and the others as a return, each to its location' do
          preview = runner.refund_preview(order_id: order['id'], params: { 'mode' => 'items', 'restock' => true, 'items' => [{ 'line_item_id' => lines.first['id'], 'quantity' => 3 }] })
          expect(preview).to include(restocked_items: 1, restock_locations: ['Shop location', 'Warehouse'])

          refund({ 'mode' => 'items', 'restock' => true, 'items' => [{ 'line_item_id' => lines.first['id'], 'quantity' => 3 }] })

          expect(restocked(['CANCEL', 1, main], ['RETURN', 2, warehouse])).to have_been_made.once
        end

        it 'does the same when the store lists the line twice in a full refund' do
          line = lines.first
          suggested = [{ lineItem: { id: line['id'] }, quantity: 2, restockType: 'RETURN' }, { lineItem: { id: line['id'] }, quantity: 1, restockType: 'NO_RESTOCK' }]
          stub_shopify(:refund_suggestion, data: { order: { id: order['id'], name: order['name'], currencyCode: currency, suggestedRefund: {
                         amountSet: { shopMoney: { amount: total, currencyCode: currency } }, maximumRefundableSet: { shopMoney: { amount: total, currencyCode: currency } },
                         shipping: { amountSet: { shopMoney: { amount: '0.0', currencyCode: currency } }, maximumRefundableSet: { shopMoney: { amount: '0.0', currencyCode: currency } } },
                         refundLineItems: suggested,
                         suggestedTransactions: [{ gateway: 'manual', formattedGateway: 'Manual', kind: 'SUGGESTED_REFUND',
                                                   amountSet: { shopMoney: { amount: total, currencyCode: currency } }, maximumRefundableSet: { shopMoney: { amount: total, currencyCode: currency } },
                                                   parentTransaction: { id: 'gid://shopify/OrderTransaction/1' } }]
                       } } })

          refund({ 'mode' => 'full', 'restock' => true })

          expect(restocked(['CANCEL', 1, main], ['RETURN', 2, warehouse])).to have_been_made.once
        end

        it 'counts units that have not shipped first' do
          refund({ 'mode' => 'items', 'restock' => true, 'items' => [{ 'line_item_id' => lines.first['id'], 'quantity' => 1 }] })

          expect(restocked(['CANCEL', 1, main])).to have_been_made.once
        end
      end

      context 'when the units of a line wait at two locations' do
        let(:order) do
          shopify_fixture('order_details_open')['order'].tap do |found|
            found['lineItems']['nodes'] = [found['lineItems']['nodes'].first.merge('quantity' => 3, 'refundableQuantity' => 3, 'unfulfilledQuantity' => 3)]
          end
        end

        it 'spreads them over the locations that keep them' do
          with_scopes
          stub_assigned_locations([main, [[lines.first, 2]]], [warehouse, [[lines.first, 1]]])

          refund({ 'mode' => 'items', 'restock' => true, 'items' => [{ 'line_item_id' => lines.first['id'], 'quantity' => 3 }] })

          expect(restocked(['CANCEL', 2, main], ['CANCEL', 1, warehouse])).to have_been_made.once
        end
      end

      it 'restocks nothing when the app lacks one of the two scopes, and names it in the confirmation' do
        record.update!(scopes: record.scopes + %w[read_locations])

        preview = runner.refund_preview(order_id: order['id'], params: { 'mode' => 'full', 'restock' => true })
        expect(preview).to include(restocked_items: 0, restock_locations: [], left_out_items: lines.size, missing_scopes: %w[read_merchant_managed_fulfillment_orders])

        expect(refund({ 'mode' => 'full', 'restock' => true }).outcome).to eq('accepted')
        expect(location_requests).not_to have_been_made
        expect(mutation_requests('refund_create') { |variables| variables.dig('input', 'refundLineItems').all? { |item| item['restockType'] == 'NO_RESTOCK' && !item.key?('locationId') } })
          .to have_been_made.once
      end
    end

    it 'refunds chosen items, within the quantity that can still be refunded' do
      stub_suggestion(amount: '100.0')
      stub_refund('100.0')
      first = lines.first

      expect(refund({ 'mode' => 'items', 'items' => [{ 'line_item_id' => first['id'], 'quantity' => 1 }] }).outcome).to eq('accepted')
      expect(refund({ 'mode' => 'items', 'items' => [{ 'line_item_id' => first['id'], 'quantity' => 99 }] }, id: 'action-refund-0004').refusal).to eq('invalid_quantity')
      expect(refund({ 'mode' => 'items', 'items' => [{ 'line_item_id' => 'gid://shopify/LineItem/0', 'quantity' => 1 }] }, id: 'action-refund-0005').refusal).to eq('unknown_item')
    end

    it 'makes one refund when the answer was lost and the same confirmation is sent again' do
      stub_suggestion
      lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation refund_create') }.to_timeout

      first = refund({ 'mode' => 'amount', 'amount' => '20.00' })
      expect(first.outcome).to eq('unknown')
      expect(notes).to be_empty

      remove_request_stub(lost)
      stub_refund('20.0')
      second = refund({ 'mode' => 'amount', 'amount' => '20.00' })

      expect(second.id).to eq(first.id)
      expect(second.outcome).to eq('accepted')
      # Both requests carried the same idempotency key: the store makes one refund of them.
      expect(mutation_requests('refund_create') { |variables| variables['key'] == 'action-refund-0001' }).to have_been_made.twice
      expect(Inclamo::OrderAction.where(action: 'refund').count).to eq(1)
      expect(notes.size).to eq(1)
    end

    it 'makes one refund when the answer to a full refund was lost: the same refund is sent again, not worked out again' do
      stub_suggestion
      lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation refund_create') }.to_timeout

      first = refund({ 'mode' => 'full' })
      expect(first.outcome).to eq('unknown')

      # The store made the refund: nothing is left to refund now.
      remove_request_stub(lost)
      stub_suggestion(amount: '0.0')
      stub_refund(total)
      second = refund({ 'mode' => 'full' })

      expect(second).to have_attributes(id: first.id, outcome: 'accepted')
      expect(second.progress['refunded']).to eq("#{total} #{currency}")
      sent = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.select { |signature| signature.body.to_s.include?('mutation refund_create') }
      expect(sent.size).to eq(1) # both requests carried the very same body
      expect(mutation_requests('refund_create')).to have_been_made.twice
      expect(a_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('query refund_suggestion') }).to have_been_made.once
      expect(notes.size).to eq(1)
    end

    describe 'an answer that was lost, when the panel is read' do
      def lose_refund
        stub_suggestion
        lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation refund_create') }.to_timeout
        refund({ 'mode' => 'amount', 'amount' => '20.00' }).tap { remove_request_stub(lost) }
      end

      def order_with_refunds(*refunds)
        stub_shopify(:order_details_limited, data: { order: order.merge('refunds' => refunds) })
      end

      def made(amount, id: 'gid://shopify/Refund/5', at: Time.current, note: 'Inclamo refund action-refund-0001', currency_code: currency)
        { 'id' => id, 'createdAt' => at.iso8601, 'note' => note, 'totalRefundedSet' => { 'shopMoney' => { 'amount' => amount, 'currencyCode' => currency_code } } }
      end

      it 'finds the refund in the order and asks the store for nothing' do
        first = lose_refund
        order_with_refunds(made('5.0', id: 'gid://shopify/Refund/4', at: 2.days.ago), made('20.0'))

        runner.settle_open!

        expect(first.reload).to have_attributes(outcome: 'accepted')
        expect(first.progress).to include('refund_id' => 'gid://shopify/Refund/5', 'refunded' => "20.0 #{currency}")
        expect(notes).to eq(["Refunded 20.0 #{currency} on order #1001."])
        expect(mutation_requests('refund_create')).to have_been_made.once
      end

      it 'stays unknown while the order shows no such refund' do
        first = lose_refund
        order_with_refunds(made('20.0', at: 1.day.ago, note: nil))

        runner.settle_open!

        expect(first.reload.outcome).to eq('unknown')
        expect(mutation_requests('refund_create')).to have_been_made.once
      end

      it 'does not claim a manual refund of the same amount made just before the attempt' do
        manual = made('20.0', at: 30.seconds.ago, note: nil)
        stub_shopify(:order_details, data: { order: order.merge('refunds' => [manual]) })
        first = lose_refund
        order_with_refunds(manual)

        runner.settle_open!

        expect(first.reload.outcome).to eq('unknown')
        expect(first.progress['refund_id']).to be_nil
        expect(notes).to be_empty
        expect(mutation_requests('refund_create')).to have_been_made.once
      end

      it 'does not claim another attempt with the same amount made after this one' do
        first = lose_refund
        order_with_refunds(made('20.0', note: 'Inclamo refund another-action'))

        runner.settle_open!

        expect(first.reload.outcome).to eq('unknown')
        expect(notes).to be_empty
      end

      it 'leaves an ambiguous marker unknown instead of choosing the first refund' do
        first = lose_refund
        order_with_refunds(made('20.0'), made('20.0', id: 'gid://shopify/Refund/6'))

        runner.settle_open!

        expect(first.reload.outcome).to eq('unknown')
        expect(notes).to be_empty
      end

      it 'requires the recorded amount and currency even when the marker matches' do
        first = lose_refund
        order_with_refunds(made('21.0'), made('20.0', id: 'gid://shopify/Refund/6', currency_code: 'USD'))

        runner.settle_open!

        expect(first.reload.outcome).to eq('unknown')
        expect(notes).to be_empty
      end

      it 'leaves an older attempt without a sent marker unknown' do
        first = lose_refund
        old_input = JSON.parse(first.progress['input']).except('note').to_json
        first.update!(progress: first.progress.merge('input' => old_input))
        order_with_refunds(made('20.0'))

        runner.settle_open!

        expect(first.reload.outcome).to eq('unknown')
        expect(notes).to be_empty
        expect(mutation_requests('refund_create')).to have_been_made.once
      end

      it 'is refused when the store was never asked for the refund' do
        stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('query refund_suggestion') }.to_timeout
        first = refund({ 'mode' => 'amount', 'amount' => '20.00' })
        expect(first.outcome).to eq('unknown')

        runner.settle_open!

        expect(first.reload).to have_attributes(outcome: 'refused', refusal: 'store_unreachable')
        expect(mutation_requests('refund_create')).not_to have_been_made
      end

      describe 'and the money of the order is to be given back again' do
        let(:elsewhere) { create(:conversation, account: account) }

        def from(other)
          described_class.new(account: account, account_user: AccountUser.find_by(account: account, user: admin), conversation: other)
        end

        it 'refuses another refund while the first may have been made, and names the conversation of the first' do
          first = lose_refund
          order_with_refunds

          second = from(elsewhere).perform(action: 'refund', action_id: 'action-refund-0002', order_id: order['id'], params: { 'mode' => 'amount', 'amount' => '20.00' })

          expect(second).to have_attributes(outcome: 'refused', refusal: 'attempt_open')
          expect(second.as_json[:result]).to eq('open_attempt' => { 'action' => 'refund', 'conversation_id' => conversation.display_id })
          expect(first.reload.outcome).to eq('unknown')
          expect(mutation_requests('refund_create')).to have_been_made.once
        end

        it 'refuses it also when the store shows only now that it made the first' do
          first = lose_refund
          order_with_refunds(made('20.0'))

          expect(refund({ 'mode' => 'amount', 'amount' => '20.00' }, id: 'action-refund-0002')).to have_attributes(outcome: 'refused', refusal: 'attempt_open')
          expect(first.reload.outcome).to eq('accepted')
          expect(mutation_requests('refund_create')).to have_been_made.once
        end

        it 'refuses a cancellation that refunds, not one that does not' do
          lose_refund
          order_with_refunds
          stub_const('Inclamo::Shopify::Actions::Cancel::POLL', 0)
          stub_shopify(:order_cancel, data: { orderCancel: { job: { id: 'gid://shopify/Job/1', done: true }, orderCancelUserErrors: [] } })
          stub_shopify(:job_status, data: { job: { id: 'gid://shopify/Job/1', done: true } })
          cancel = ->(id, back) { runner.perform(action: 'cancel', action_id: id, order_id: order['id'], params: { 'reason' => 'customer', 'refund' => back }) }

          expect(cancel.call('action-cancel-0001', true)).to have_attributes(outcome: 'refused', refusal: 'attempt_open')
          expect(mutation_requests('order_cancel')).not_to have_been_made

          stub_shopify(:order_details_limited, data: { order: order.merge('cancelledAt' => '2026-11-05T12:00:00Z') })
          expect(cancel.call('action-cancel-0002', false).outcome).to eq('accepted')
        end

        it 'makes it once the first is known not to have been sent' do
          silent = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('query refund_suggestion') }.to_timeout
          first = refund({ 'mode' => 'amount', 'amount' => '20.00' })
          remove_request_stub(silent)
          stub_suggestion
          stub_refund('20.0')

          expect(refund({ 'mode' => 'amount', 'amount' => '20.00' }, id: 'action-refund-0002').outcome).to eq('accepted')
          expect(first.reload.outcome).to eq('refused')
        end

        it 'sends the first again under its own id, unless the store has made it by then' do
          first = lose_refund
          first.update!(created_at: 1.day.ago)
          order_with_refunds
          stub_refund('20.0')

          expect(refund({ 'mode' => 'amount', 'amount' => '20.00' })).to have_attributes(id: first.id, outcome: 'accepted')
          expect(mutation_requests('refund_create') { |variables| variables['key'] == 'action-refund-0001' }).to have_been_made.twice

          first.reload.update!(outcome: 'unknown', progress: first.progress.except('refund_id'))
          order_with_refunds(made('20.0'))
          expect(refund({ 'mode' => 'amount', 'amount' => '20.00' }).outcome).to eq('accepted')
          expect(mutation_requests('refund_create')).to have_been_made.twice
        end

        it 'does not send an old one again while the store cannot be read for it' do
          first = lose_refund
          first.update!(created_at: 1.day.ago)
          stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('query order_details_limited') }.to_timeout
          stub_refund('20.0')

          expect(refund({ 'mode' => 'amount', 'amount' => '20.00' })).to have_attributes(id: first.id, outcome: 'unknown')
          expect(mutation_requests('refund_create')).to have_been_made.once
        end
      end
    end

    it 'shows the reason of the store when it refuses the refund' do
      stub_suggestion
      stub_shopify(:refund_create, data: { refundCreate: { refund: nil, userErrors: [{ field: ['transactions'], message: 'Refund amount exceeds the amount available' }] } })

      expect(refund({ 'mode' => 'amount', 'amount' => '20.00' })).to have_attributes(outcome: 'refused', store_message: 'Refund amount exceeds the amount available')
    end

    it 'shows in the confirmation the amount, its currency and where the money goes, without changing anything' do
      stub_suggestion

      preview = runner.refund_preview(order_id: order['id'], params: { 'mode' => 'amount', 'amount' => '20.00', 'notify' => true })

      expect(preview).to include(amount: '20.0', currency: currency, maximum: total.to_d.to_s('F'), notify: true, destinations: [{ gateway: 'Manual', amount: '20.0' }])
      expect(mutation_requests('refund_create')).not_to have_been_made
      expect(Inclamo::OrderAction.count).to eq(0)
    end
  end

  describe 'free replacement' do
    let(:draft_id) { 'gid://shopify/DraftOrder/77' }
    let(:kept) { [{ 'line_item_id' => lines.first['id'], 'quantity' => 1 }] }

    def stub_draft_create
      stub_shopify(:replacement_draft_create, data: { draftOrderCreateFromOrder: { draftOrder: { id: draft_id, name: '#D7', lineItems: {
                     nodes: lines.each_with_index.map do |line, index|
                       { id: "gid://shopify/DraftOrderLineItem/#{index}", title: line['title'], variantTitle: line['variantTitle'], sku: line['sku'],
                         quantity: line['quantity'], custom: false, variant: { id: "gid://shopify/ProductVariant/#{index + 1}" } }
                     end
                   } }, userErrors: [] } })
    end

    def stub_draft_update(total: '0.0', errors: [])
      stub_shopify(:replacement_draft_update, data: { draftOrderUpdate: { draftOrder: errors.empty? ? { id: draft_id, totalPriceSet: { shopMoney: { amount: total, currencyCode: currency } } } : nil, userErrors: errors } })
    end

    def stub_draft_complete(errors: [])
      stub_shopify(:replacement_draft_complete, data: { draftOrderComplete: { draftOrder: errors.empty? ? { id: draft_id, order: { id: 'gid://shopify/Order/9', name: '#1050' } } : nil, userErrors: errors } })
    end

    def stub_draft_delete(errors: [])
      stub_shopify(:replacement_draft_delete, data: { draftOrderDelete: { deletedId: errors.empty? ? draft_id : nil, userErrors: errors } })
    end

    def replace(params = { 'items' => kept }, id: 'action-replacement-0001')
      runner.perform(action: 'replacement', action_id: id, order_id: order['id'], params: params)
    end

    it 'creates a new order with the kept items, fully discounted, shipping free, naming the original' do
      stub_draft_create
      stub_draft_update
      stub_draft_complete

      result = replace

      expect(result.outcome).to eq('accepted')
      expect(result.progress).to include('new_order_number' => '#1050')
      expect(mutation_requests('replacement_draft_update') do |variables|
        input = variables['input']
        input['lineItems'] == [{ 'variantId' => 'gid://shopify/ProductVariant/1', 'quantity' => 1 }] &&
          input['appliedDiscount'].slice('valueType', 'value') == { 'valueType' => 'PERCENTAGE', 'value' => 100 } &&
          input.dig('shippingLine', 'priceWithCurrency', 'amount') == '0' && input['tags'] == ['replacement'] && input['note'].include?('#1001')
      end).to have_been_made.once
      expect(notes).to eq(['Created replacement order #1050 for order #1001, free of charge.'])
    end

    it 'keeps every item when the agent removed none' do
      stub_draft_create
      stub_draft_update
      stub_draft_complete

      replace({})

      expect(mutation_requests('replacement_draft_update') { |variables| variables.dig('input', 'lineItems').size == lines.size }).to have_been_made.once
    end

    it 'does not let the agent add quantity or unknown items, and creates nothing then' do
      expect(replace({ 'items' => [{ 'line_item_id' => lines.first['id'], 'quantity' => lines.first['quantity'] + 1 }] }).refusal).to eq('invalid_quantity')
      expect(replace({ 'items' => [{ 'line_item_id' => 'gid://shopify/LineItem/0', 'quantity' => 1 }] }, id: 'action-replacement-0002').refusal).to eq('unknown_item')
      expect(mutation_requests('replacement_draft_create')).not_to have_been_made
    end

    it 'does not send again a unit the order no longer holds' do
      lines.first['currentQuantity'] = 0
      stub_shopify(:order_details, data: { order: order })

      expect(replace.refusal).to eq('invalid_quantity')
      expect(mutation_requests('replacement_draft_create')).not_to have_been_made
    end

    it 'is not made for a cancelled order' do
      stub_shopify(:order_details, data: { order: order.merge('cancelledAt' => '2026-11-05T12:00:00Z') })

      expect(replace.refusal).to eq('already_cancelled')
      expect(mutation_requests('replacement_draft_create')).not_to have_been_made
    end

    it 'removes the draft when the store cannot supply an item, so nothing is left behind' do
      stub_draft_create
      stub_draft_update
      stub_draft_complete(errors: [{ field: ['id'], message: 'Item is no longer available' }])
      stub_draft_delete

      result = replace

      expect(result).to have_attributes(outcome: 'refused', refusal: 'store_refused', store_message: 'Item is no longer available')
      expect(mutation_requests('replacement_draft_delete')).to have_been_made.once
      expect(notes).to be_empty
    end

    it 'removes the draft when the store answers the completion with errors' do
      stub_draft_create
      stub_draft_update
      stub_shopify(:replacement_draft_complete, errors: [{ message: 'Internal error. Looks like something went wrong on our end.' }])
      stub_draft_delete

      result = replace

      expect(result).to have_attributes(outcome: 'refused', refusal: 'store_refused', store_message: 'Internal error. Looks like something went wrong on our end.')
      expect(mutation_requests('replacement_draft_delete')).to have_been_made.once
    end

    it 'names the draft when the store throttles both the update and the removal' do
      stub_draft_create
      stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].match?(/^mutation replacement_draft_(update|delete)\b/) }
                                              .to_return(status: 429, headers: { 'Retry-After' => '60' })

      result = replace

      expect(result).to have_attributes(outcome: 'refused', refusal: 'store_unreachable')
      expect(result.store_message).to include('throttled', '#D7', 'https://admin.shopify.com/store/example-store/draft_orders/77')
      expect(mutation_requests('replacement_draft_complete')).not_to have_been_made
    end

    it 'names the variant of each kept line, also when variants of one product share its title' do
      shirts = %w[S M L].each_with_index.map do |size, index|
        lines.first.merge('id' => "gid://shopify/LineItem/#{index + 1}", 'title' => 'Shirt', 'variantTitle' => size, 'sku' => "SHIRT-#{size}")
      end
      order['lineItems']['nodes'] = shirts
      stub_shopify(:order_details, data: { order: order })
      # The store leaves out the line that was removed from the order.
      stub_shopify(:replacement_draft_create, data: { draftOrderCreateFromOrder: { draftOrder: { id: draft_id, name: '#D7', lineItems: {
                     nodes: [['M', 22], ['L', 33]].map do |size, variant|
                       { id: "gid://shopify/DraftOrderLineItem/#{variant}", title: 'Shirt', variantTitle: size, sku: "SHIRT-#{size}", quantity: 1, custom: false,
                         variant: { id: "gid://shopify/ProductVariant/#{variant}" } }
                     end
                   } }, userErrors: [] } })
      stub_draft_update
      stub_draft_complete

      replace({ 'items' => [{ 'line_item_id' => 'gid://shopify/LineItem/2', 'quantity' => 1 }] })

      expect(mutation_requests('replacement_draft_update') { |variables| variables.dig('input', 'lineItems') == [{ 'variantId' => 'gid://shopify/ProductVariant/22', 'quantity' => 1 }] })
        .to have_been_made.once
    end

    it 'leaves a replacement another request is working on alone when the panel is read' do
      in_flight = Inclamo::OrderAction.create!(account: account, conversation: conversation, user: admin, action_id: 'action-replacement-0009', action: 'replacement',
                                               order_id: order['id'], order_number: '#1001', outcome: 'pending')

      runner.settle_open!

      expect(in_flight.reload.outcome).to eq('pending')
      expect(WebMock).not_to have_requested(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation') }
    end

    it 'settles a replacement whose answer was lost by reading its draft, when the panel is read' do
      stub_draft_create
      stub_draft_update
      lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation replacement_draft_complete') }.to_timeout
      first = replace
      remove_request_stub(lost)
      stub_shopify(:replacement_draft, data: { draftOrder: { id: draft_id, name: '#D7', status: 'COMPLETED', order: { id: 'gid://shopify/Order/9', name: '#1050' } } })

      runner.settle_open!

      expect(first.reload).to have_attributes(outcome: 'accepted')
      expect(first.progress['new_order_number']).to eq('#1050')
      expect(mutation_requests('replacement_draft_complete')).to have_been_made.once
      expect(notes).to eq(['Created replacement order #1050 for order #1001, free of charge.'])
    end

    it 'names the draft with a link when it could not be removed' do
      stub_draft_create
      stub_draft_update(errors: [{ field: ['lineItems'], message: 'Variant is unavailable' }])
      stub_draft_delete(errors: [{ field: ['id'], message: 'Draft order is locked' }])

      result = replace

      expect(result.outcome).to eq('refused')
      expect(result.store_message).to include('Variant is unavailable', '#D7', 'https://admin.shopify.com/store/example-store/draft_orders/77')
    end

    it 'does not complete a replacement that would cost the customer anything' do
      stub_draft_create
      stub_draft_update(total: '12.5')
      stub_draft_delete

      result = replace

      expect(result.refusal).to eq('not_free')
      expect(mutation_requests('replacement_draft_complete')).not_to have_been_made
    end

    it 'makes one order when the answer to the completion was lost and the confirmation is sent again' do
      stub_draft_create
      stub_draft_update
      lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation replacement_draft_complete') }.to_timeout

      first = replace
      expect(first.outcome).to eq('unknown')

      remove_request_stub(lost)
      stub_shopify(:replacement_draft, data: { draftOrder: { id: draft_id, name: '#D7', status: 'COMPLETED', order: { id: 'gid://shopify/Order/9', name: '#1050' } } })
      second = replace

      expect(second.id).to eq(first.id)
      expect(second.outcome).to eq('accepted')
      expect(second.progress['new_order_number']).to eq('#1050')
      expect(mutation_requests('replacement_draft_create')).to have_been_made.once
      expect(mutation_requests('replacement_draft_complete')).to have_been_made.once
      expect(notes.size).to eq(1)
    end

    it 'does not create another draft when the creation answer was lost' do
      lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation replacement_draft_create') }.to_timeout

      first = replace
      expect(first.outcome).to eq('unknown')
      expect(first.progress).to include('creation_attempted' => true)
      expect(first.progress['draft_id']).to be_nil

      remove_request_stub(lost)
      stub_draft_create
      stub_draft_update
      stub_draft_complete
      runner.settle_open!
      2.times do
        expect(replace).to have_attributes(id: first.id, outcome: 'unknown')
      end

      expect(mutation_requests('replacement_draft_create')).to have_been_made.once
      expect(mutation_requests('replacement_draft_update')).not_to have_been_made
      expect(mutation_requests('replacement_draft_complete')).not_to have_been_made
      expect(notes).to be_empty
    end

    describe 'when another replacement of the order is still open' do
      # The first replacement: its draft is made, and the answer to its completion is lost.
      def lose_replacement
        stub_draft_create
        stub_draft_update
        lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation replacement_draft_complete') }.to_timeout
        replace.tap do
          remove_request_stub(lost)
          stub_draft_complete
          stub_shopify(:replacement_draft, data: { draftOrder: { id: draft_id, name: '#D7', status: 'OPEN', order: nil } })
        end
      end

      it 'refuses a second one, and completes the first when that is sent again' do
        first = lose_replacement

        expect(replace(id: 'action-replacement-0002')).to have_attributes(outcome: 'refused', refusal: 'attempt_open')
        expect(replace).to have_attributes(id: first.id, outcome: 'accepted')
        expect(mutation_requests('replacement_draft_create')).to have_been_made.once
      end

      it 'removes the draft of the first when the order no longer holds what it was to send' do
        lose_replacement
        lines.first['currentQuantity'] = 0
        stub_shopify(:order_details, data: { order: order })
        Inclamo::Shopify::OrderReader.forget!(account.id)
        stub_draft_delete

        expect(replace).to have_attributes(outcome: 'refused', refusal: 'invalid_quantity')
        expect(mutation_requests('replacement_draft_delete')).to have_been_made.once
      end

      it 'does not wait for one that can never become an order: its draft was not named in time' do
        lost = stub_request(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation replacement_draft_create') }.to_timeout
        first = replace
        remove_request_stub(lost)
        stub_draft_create
        stub_draft_update
        stub_draft_complete

        expect(replace(id: 'action-replacement-0002').outcome).to eq('accepted')
        expect(first.reload.outcome).to eq('unknown')
      end
    end

    it 'does not repeat creation after a worker stops before recording the draft id' do
      unfinished = Inclamo::OrderAction.create!(account: account, conversation: conversation, user: admin, action_id: 'action-replacement-0001', action: 'replacement',
                                                order_id: order['id'], order_number: '#1001', outcome: 'pending', params: { 'items' => kept },
                                                progress: { 'creation_attempted' => true }, updated_at: 6.minutes.ago)
      stub_draft_create
      stub_draft_update
      stub_draft_complete

      expect(replace).to have_attributes(id: unfinished.id, outcome: 'unknown')
      expect(mutation_requests('replacement_draft_create')).not_to have_been_made
      expect(notes).to be_empty
    end

    it 'is unavailable without the draft orders scope or the products scope, naming the scope' do
      record.update!(scopes: %w[read_customers read_orders write_orders read_products])
      expect(replace.refusal).to eq('missing_scope')
      expect(record.missing_scopes_for('replacement')).to eq(%w[write_draft_orders])

      record.update!(scopes: %w[read_customers read_orders write_orders write_draft_orders])
      expect(record.missing_scopes_for('replacement')).to eq(%w[read_products])
      expect(record.unavailable_reason('refund')).to be_nil
      expect(WebMock).not_to have_requested(:post, shopify_graphql_url).with { |r| JSON.parse(r.body)['query'].include?('mutation') }
    end
  end
end
