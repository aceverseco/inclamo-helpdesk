import { mount } from '@vue/test-utils';
import CancelDialog from '../components/CancelDialog.vue';
import RefundDialog from '../components/RefundDialog.vue';
import AddressDialog from '../components/AddressDialog.vue';
import ReplacementDialog from '../components/ReplacementDialog.vue';
import ConnectDialog from '../components/ConnectDialog.vue';
import OrderRolesPage from '../components/OrderRolesPage.vue';
import ActionDialog from '../components/ActionDialog.vue';
import InclamoAPI from '../api';
import { stubs, order, flush } from './helpers';

vi.mock('../api', () => ({
  default: {
    performAction: vi.fn(),
    refundPreview: vi.fn(),
    cancelPreview: vi.fn(),
    connect: vi.fn(),
    getRoles: vi.fn(),
    giveRole: vi.fn(),
    setPermission: vi.fn(),
    takeRole: vi.fn(),
  },
}));

const open = async (component, props = {}, argument) => {
  const wrapper = mount(component, { props: { conversationId: 7, order: order(), ...props }, global: { stubs } });
  await wrapper.vm.open(argument);
  await flush();
  return wrapper;
};
const confirm = async wrapper => {
  await wrapper.find('[data-testid="dialog-confirm"]').trigger('click');
  await flush();
};
const sent = () => InclamoAPI.performAction.mock.calls.at(-1)[1];
const accepted = { data: { outcome: 'accepted', action: 'x' } };

describe('CancelDialog', () => {
  beforeEach(() => InclamoAPI.cancelPreview.mockResolvedValue({ data: { amount: '125.00', currency: 'USD' } }));

  it('blocks confirming an unknown amount and recovers on retry', async () => {
    InclamoAPI.cancelPreview.mockRejectedValueOnce(new Error('offline'));
    const wrapper = await open(CancelDialog);
    expect(wrapper.find('[data-testid="dialog-confirm"]').element.disabled).toBe(true);
    await wrapper.find('[data-testid="inclamo-cancel-preview-error"] button').trigger('click');
    await flush();
    expect(wrapper.find('[data-testid="inclamo-cancel-amount"]').text()).toContain('125');
    expect(wrapper.find('[data-testid="dialog-confirm"]').element.disabled).toBe(false);
  });

  it('starts without a refund and disables its checkbox when the right is missing', async () => {
    InclamoAPI.cancelPreview.mockResolvedValue({ data: {} });
    const wrapper = await open(CancelDialog, { canRefund: false });
    expect(wrapper.find('[data-testid="inclamo-cancel-refund"]').element.disabled).toBe(true);
    expect(wrapper.find('[data-testid="inclamo-cancel-refund"]').element.checked).toBe(false);
    expect(wrapper.find('[data-testid="inclamo-cancel-amount"]').text()).toContain('No money');
  });
  it('says that cancelling cannot be undone and sends the choices with one action id', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const wrapper = await open(CancelDialog);

    expect(wrapper.find('[data-testid="dialog-title"]').text()).toContain('#1001');
    expect(wrapper.find('[data-testid="inclamo-cancel-warning"]').text()).toContain('cannot be undone');
    await wrapper.find('[data-testid="inclamo-cancel-reason"]').setValue('INVENTORY');
    await confirm(wrapper);

    expect(InclamoAPI.performAction).toHaveBeenCalledTimes(1);
    expect(sent()).toMatchObject({ action_name: 'cancel', order_id: 'gid://shopify/Order/1', params: { reason: 'INVENTORY', refund: true, restock: true, notify: false } });
    expect(sent().action_id).toMatch(/^[A-Za-z0-9-]{8,64}$/);
    expect(wrapper.emitted('done')).toHaveLength(1);
    expect(wrapper.find('[data-testid="dialog"]').exists()).toBe(false);
  });

  it('warns that the items have shipped, and leaves them out of stock unless the agent says they came back', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const wrapper = await open(CancelDialog, { order: order({ shipped: true }) });

    expect(wrapper.find('[data-testid="inclamo-cancel-shipped"]').text()).toContain('have shipped');
    await confirm(wrapper);
    expect(sent().params.restock).toBe(false);

    const unshipped = await open(CancelDialog, { order: order({ shipped: false }) });
    expect(unshipped.find('[data-testid="inclamo-cancel-shipped"]').exists()).toBe(false);
  });

  it('shows the reason of the store when it refuses, and stays open', async () => {
    InclamoAPI.performAction.mockResolvedValue({ data: { outcome: 'refused', refusal: 'store_refused', store_message: 'Cannot cancel an order with an active return' } });
    const wrapper = await open(CancelDialog);
    await confirm(wrapper);

    expect(wrapper.find('[data-testid="inclamo-action-message"]').text()).toContain('Cannot cancel an order with an active return');
    expect(wrapper.emitted('done')).toBeUndefined();
  });

  it('reports an unknown outcome as unknown and does not let the same dialog act again', async () => {
    InclamoAPI.performAction.mockResolvedValue({ data: { outcome: 'unknown' } });
    const wrapper = await open(CancelDialog);
    await confirm(wrapper);

    expect(wrapper.find('[data-testid="inclamo-action-message"]').text()).toContain('outcome is unknown');
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();
    await confirm(wrapper);
    expect(InclamoAPI.performAction).toHaveBeenCalledTimes(1);
  });

  it('keeps the same action id when the request got no answer, so a retry cannot act twice', async () => {
    InclamoAPI.performAction.mockRejectedValueOnce(new Error('network')).mockResolvedValueOnce(accepted);
    const wrapper = await open(CancelDialog);
    await confirm(wrapper);
    const first = InclamoAPI.performAction.mock.calls[0][1].action_id;
    await confirm(wrapper);

    expect(InclamoAPI.performAction.mock.calls[1][1].action_id).toBe(first);
  });

  it('lets the same id be sent again while an earlier send of it is still at the store', async () => {
    InclamoAPI.performAction.mockResolvedValueOnce({ data: { outcome: 'pending' } }).mockResolvedValueOnce(accepted);
    const wrapper = await open(CancelDialog);
    await confirm(wrapper);

    expect(wrapper.find('[data-testid="inclamo-action-message"]').text()).toContain('outcome is unknown');
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeUndefined();
    await confirm(wrapper);
    expect(InclamoAPI.performAction.mock.calls[1][1].action_id).toBe(InclamoAPI.performAction.mock.calls[0][1].action_id);
  });

  it('says a cancellation is still running', async () => {
    InclamoAPI.performAction.mockResolvedValue({ data: { outcome: 'running' } });
    const wrapper = await open(CancelDialog);
    await confirm(wrapper);

    expect(wrapper.find('[data-testid="inclamo-action-message"]').text()).toContain('still working');
    expect(wrapper.emitted('done')).toHaveLength(1);
  });
});

describe('ActionDialog', () => {
  it('sends again exactly what it sent when that got no answer, whatever the form holds by then', async () => {
    InclamoAPI.performAction.mockRejectedValueOnce(new Error('network')).mockResolvedValueOnce(accepted);
    let quantity = 1;
    const wrapper = mount(ActionDialog, {
      props: { conversationId: 7, title: 'Act', confirmLabel: 'Go', build: () => ({ action_name: 'new_order', params: { quantity } }) },
      slots: { default: '<input data-testid="field" />' },
      global: { stubs },
    });
    wrapper.vm.open();
    await flush();

    await confirm(wrapper);
    expect(wrapper.find('[data-testid="inclamo-action-form"]').attributes('disabled')).toBeDefined();
    quantity = 3;
    await confirm(wrapper);

    const [first, second] = InclamoAPI.performAction.mock.calls.map(call => call[1]);
    expect(second).toEqual(first);
    expect(second.params.quantity).toBe(1);
  });

  it('lets the form be changed again after a refusal, and sends it with a new id', async () => {
    InclamoAPI.performAction.mockResolvedValueOnce({ data: { outcome: 'refused', refusal: 'store_refused', store_message: 'No' } }).mockResolvedValueOnce(accepted);
    let quantity = 1;
    const wrapper = mount(ActionDialog, {
      props: { conversationId: 7, title: 'Act', confirmLabel: 'Go', build: () => ({ action_name: 'new_order', params: { quantity } }) },
      global: { stubs },
    });
    wrapper.vm.open();
    await flush();

    await confirm(wrapper);
    expect(wrapper.find('[data-testid="inclamo-action-form"]').attributes('disabled')).toBeUndefined();
    quantity = 2;
    await confirm(wrapper);

    const [first, second] = InclamoAPI.performAction.mock.calls.map(call => call[1]);
    expect(second.params.quantity).toBe(2);
    expect(second.action_id).not.toBe(first.action_id);
  });
});

describe('A dialog closed without an answer and opened again', () => {
  const lost = () => InclamoAPI.performAction.mockRejectedValueOnce(new Error('network'));
  const reopen = async wrapper => {
    wrapper.findComponent({ name: 'Dialog' }).vm.close();
    wrapper.vm.open();
    await flush();
  };
  const refund = async (wrapper, amount) => {
    InclamoAPI.refundPreview.mockResolvedValue({ data: { amount, currency: 'EUR', destinations: [] } });
    await wrapper.find('[data-testid="inclamo-refund-mode-amount"]').setValue();
    await wrapper.find('[data-testid="inclamo-refund-amount"]').setValue(amount);
    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await flush();
    await confirm(wrapper);
  };
  const ids = () => InclamoAPI.performAction.mock.calls.map(call => call[1].action_id);
  beforeEach(() => InclamoAPI.performAction.mockReset().mockResolvedValue(accepted));

  it('sends the same refund under the same id, so the money goes back once', async () => {
    lost();
    InclamoAPI.refundPreview.mockResolvedValue({ data: { amount: '20.0', currency: 'EUR', destinations: [] } });
    // Opened for what an items edit left due back, then for the same amount typed in.
    const wrapper = await open(RefundDialog, {}, { amount: '20.0', currency: 'EUR' });
    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await flush();
    await confirm(wrapper);
    await reopen(wrapper);
    expect(wrapper.find('[data-testid="inclamo-action-form"]').attributes('disabled')).toBeUndefined();
    await wrapper.find('[data-testid="inclamo-refund-restock"]').setValue(true);
    await refund(wrapper, '20');

    expect(ids()[1]).toBe(ids()[0]);
    expect(wrapper.emitted('done')).toHaveLength(1);
    // Answered by now: the same amount once more is a refund of its own.
    await reopen(wrapper);
    await refund(wrapper, '20');
    expect(ids()[2]).not.toBe(ids()[0]);
  });

  it('sends a refund of another amount as a new one, and still knows the first', async () => {
    lost();
    const wrapper = await open(RefundDialog);
    await refund(wrapper, '20');
    await reopen(wrapper);
    await refund(wrapper, '30');
    expect(sent().params.amount).toBe('30');
    expect(ids()[1]).not.toBe(ids()[0]);
    expect(wrapper.emitted('done')).toHaveLength(1);

    await reopen(wrapper);
    await refund(wrapper, '20');
    expect(ids()[2]).toBe(ids()[0]);
  });

  it('takes the same amount for a new refund once the panel was read again and shows the order as it is', async () => {
    lost();
    const wrapper = await open(RefundDialog);
    await refund(wrapper, '20');
    wrapper.findComponent({ name: 'Dialog' }).vm.close();
    await wrapper.setProps({ order: order({ refundable: { amount: '34.0', currency: 'EUR' } }) });
    await reopen(wrapper);
    await refund(wrapper, '20');

    expect(ids()[1]).not.toBe(ids()[0]);
  });

  it('knows the request while it is on its way, whatever the panel shows meanwhile', async () => {
    let answer;
    InclamoAPI.performAction.mockReturnValueOnce(new Promise(resolve => { answer = resolve; }));
    const wrapper = await open(RefundDialog);
    await refund(wrapper, '20');
    await wrapper.setProps({ order: order() });
    await reopen(wrapper);
    await refund(wrapper, '20');

    expect(ids()).toHaveLength(2);
    expect(ids()[1]).toBe(ids()[0]);
    answer(accepted);
    await flush();
  });

  it('sends the same replacement under the same id, and one of other items as a new one', async () => {
    const mug = '[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/1"]';
    lost();
    lost();
    const wrapper = await open(ReplacementDialog);
    await confirm(wrapper);
    await reopen(wrapper);
    await wrapper.find(mug).setValue('1');
    await confirm(wrapper);
    await reopen(wrapper);
    await confirm(wrapper);

    const [all, one, again] = ids();
    expect(one).not.toBe(all);
    expect(again).toBe(all);
  });
});

describe('An attempt of the same action that is still open', () => {
  const preview = { data: { amount: '54.0', currency: 'EUR', destinations: [] } };
  const attempt = (action, params, sum = {}) => ({ action, action_id: 'action-open-0001', order_id: 'gid://shopify/Order/1', outcome: 'unknown', again: { params, ...sum } });

  it('is what the refund dialog shows and sends again, as it was', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    // More than remains by now: whether the store takes it again is the store's to say.
    const params = { mode: 'amount', amount: '60', restock: false, notify: true };
    const wrapper = await open(RefundDialog, { openAttempt: attempt('refund', params, { amount: '60.0', currency: 'EUR' }) });

    expect(wrapper.find('[data-testid="inclamo-refund-preview"]').text()).toContain('60');
    expect(wrapper.find('[data-testid="inclamo-refund-amount"]').element.value).toBe('60');
    expect(wrapper.find('[data-testid="inclamo-action-form"]').attributes('disabled')).toBeDefined();
    expect(wrapper.find('[data-testid="inclamo-action-sent-as-is"]').exists()).toBe(true);
    await confirm(wrapper);

    expect(InclamoAPI.refundPreview).not.toHaveBeenCalled();
    expect(sent()).toEqual({ action_name: 'refund', order_id: 'gid://shopify/Order/1', params, action_id: 'action-open-0001' });
  });

  it('gives way to a new refund once the store has refused it', async () => {
    InclamoAPI.performAction.mockResolvedValue({ data: { outcome: 'refused', refusal: 'store_refused', store_message: 'Too much' } });
    InclamoAPI.refundPreview.mockResolvedValue(preview);
    const wrapper = await open(RefundDialog, { openAttempt: attempt('refund', { mode: 'full' }, { amount: '54.0', currency: 'EUR' }) });
    await confirm(wrapper);

    expect(wrapper.find('[data-testid="inclamo-refund-preview"]').exists()).toBe(false);
    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await flush();
    await confirm(wrapper);
    expect(sent().action_id).not.toBe('action-open-0001');
  });

  it('is sent again by the cancellation and the replacement too', async () => {
    InclamoAPI.cancelPreview.mockResolvedValue(preview);
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const cancelled = { reason: 'FRAUD', refund: true, restock: false, notify: true };
    const cancellation = await open(CancelDialog, { openAttempt: attempt('cancel', cancelled) });
    expect(cancellation.find('[data-testid="inclamo-cancel-reason"]').element.value).toBe('FRAUD');
    await confirm(cancellation);
    expect(sent()).toMatchObject({ params: cancelled, action_id: 'action-open-0001' });

    const items = [{ line_item_id: 'gid://shopify/LineItem/1', quantity: 1 }];
    const replacement = await open(ReplacementDialog, { openAttempt: attempt('replacement', { items }) });
    expect(replacement.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/1"]').element.value).toBe('1');
    await confirm(replacement);
    expect(sent()).toMatchObject({ params: { items }, action_id: 'action-open-0001' });
  });

  it('leads to its conversation when it was made from another one', async () => {
    InclamoAPI.refundPreview.mockResolvedValue(preview);
    const held = id => ({ data: { outcome: 'refused', refusal: 'attempt_open', result: { open_attempt: { action: 'refund', conversation_id: id } } } });
    const refuse = async id => {
      InclamoAPI.performAction.mockResolvedValue(held(id));
      const wrapper = await open(RefundDialog);
      await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
      await flush();
      await confirm(wrapper);
      expect(wrapper.find('[data-testid="inclamo-action-message"]').text()).toContain('not confirmed by Shopify');
      return wrapper;
    };

    const elsewhere = await refuse(12);
    const link = elsewhere.findComponent({ name: 'RouterLink' });
    expect(link.props('to')).toEqual({ name: 'inbox_conversation', params: { conversation_id: 12 } });
    expect((await refuse(7)).findComponent({ name: 'RouterLink' }).exists()).toBe(false);
  });
});

describe('RefundDialog', () => {
  const preview = { data: { amount: '20.0', currency: 'EUR', maximum: '54.0', destinations: [{ gateway: 'Visa', amount: '20.0' }], restocked_items: 0, notify: false } };

  it('refuses an amount above the refundable in the form, without asking the store', async () => {
    const wrapper = await open(RefundDialog);
    await wrapper.find('[data-testid="inclamo-refund-mode-amount"]').setValue();
    await wrapper.find('[data-testid="inclamo-refund-amount"]').setValue('60');

    expect(wrapper.find('[data-testid="inclamo-refund-above"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="inclamo-refund-calculate"]').attributes('disabled')).toBeDefined();
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();
    expect(InclamoAPI.refundPreview).not.toHaveBeenCalled();
    expect(InclamoAPI.performAction).not.toHaveBeenCalled();
  });

  it('shows the amount and where the money goes before it can be confirmed', async () => {
    InclamoAPI.refundPreview.mockResolvedValue(preview);
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const wrapper = await open(RefundDialog);
    await wrapper.find('[data-testid="inclamo-refund-mode-amount"]').setValue();
    await wrapper.find('[data-testid="inclamo-refund-amount"]').setValue('20');
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();

    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await flush();

    expect(InclamoAPI.refundPreview).toHaveBeenCalledWith(7, 'gid://shopify/Order/1', { mode: 'amount', restock: false, notify: false, amount: '20' });
    const summary = wrapper.find('[data-testid="inclamo-refund-preview"]').text();
    expect(summary).toContain('20');
    expect(summary).toContain('Visa');

    await confirm(wrapper);
    expect(sent()).toMatchObject({ action_name: 'refund', params: { mode: 'amount', amount: '20' } });
    expect(wrapper.emitted('done')).toHaveLength(1);
  });

  it('asks for the calculation again when the amount changes', async () => {
    InclamoAPI.refundPreview.mockResolvedValue(preview);
    const wrapper = await open(RefundDialog);
    await wrapper.find('[data-testid="inclamo-refund-mode-amount"]').setValue();
    await wrapper.find('[data-testid="inclamo-refund-amount"]').setValue('20');
    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await flush();

    await wrapper.find('[data-testid="inclamo-refund-amount"]').setValue('25');

    expect(wrapper.find('[data-testid="inclamo-refund-preview"]').exists()).toBe(false);
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();
  });

  it('drops a calculation that arrives after the form was changed', async () => {
    let answer;
    InclamoAPI.refundPreview.mockReturnValueOnce(new Promise(resolve => { answer = resolve; }));
    const wrapper = await open(RefundDialog);
    await wrapper.find('[data-testid="inclamo-refund-mode-amount"]').setValue();
    await wrapper.find('[data-testid="inclamo-refund-amount"]').setValue('20');
    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await wrapper.find('[data-testid="inclamo-refund-amount"]').setValue('50');
    answer(preview);
    await flush();

    expect(wrapper.find('[data-testid="inclamo-refund-preview"]').exists()).toBe(false);
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();
    expect(wrapper.find('[data-testid="inclamo-refund-calculate"]').attributes('disabled')).toBeUndefined();
  });

  it('sends the amount it showed, and asks to calculate again when the order comes to another one by then', async () => {
    InclamoAPI.refundPreview.mockResolvedValue(preview);
    InclamoAPI.performAction.mockResolvedValue({ data: { outcome: 'refused', refusal: 'amount_changed' } });
    const wrapper = await open(RefundDialog);
    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await flush();
    await confirm(wrapper);

    expect(sent().params.expected).toEqual({ amount: '20.0' });
    expect(wrapper.find('[data-testid="inclamo-action-message"]').text()).toContain('calculate again');
    expect(wrapper.find('[data-testid="inclamo-refund-preview"]').exists()).toBe(false);
  });

  const returning = extra => ({ data: { ...preview.data, restocked_items: 1, restock_locations: [], left_out_items: 0, ...extra } });
  const calculateWithRestock = async wrapper => {
    await wrapper.find('[data-testid="inclamo-refund-restock"]').setValue(true);
    await wrapper.find('[data-testid="inclamo-refund-calculate"]').trigger('click');
    await flush();
  };

  it('names where the items go back, and asks the agent for nothing more', async () => {
    InclamoAPI.refundPreview.mockResolvedValue(returning({ restock_locations: ['Shop location'] }));
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const wrapper = await open(RefundDialog);
    await calculateWithRestock(wrapper);

    expect(wrapper.find('[data-testid="inclamo-refund-location"]').text()).toContain('Shop location');
    expect(wrapper.find('select').exists()).toBe(false);
    await confirm(wrapper);
    expect(sent().params).toEqual({ mode: 'full', restock: true, notify: false, expected: { amount: '20.0' } });
  });

  it('says that the items stay out of stock when the app cannot read locations', async () => {
    InclamoAPI.refundPreview.mockResolvedValue(returning({ restocked_items: 0, left_out_items: 1, missing_scopes: ['read_locations'] }));
    const wrapper = await open(RefundDialog);
    await calculateWithRestock(wrapper);

    expect(wrapper.find('[data-testid="inclamo-refund-left-out"]').text()).toContain('read_locations');
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeUndefined();
  });

  it('says how many items stay out of stock because the store names no location for them', async () => {
    InclamoAPI.refundPreview.mockResolvedValue(returning({ restocked_items: 1, restock_locations: ['Shop location'], unplaced_items: 2 }));
    const wrapper = await open(RefundDialog);
    await calculateWithRestock(wrapper);

    expect(wrapper.find('[data-testid="inclamo-refund-unplaced"]').text()).toContain('2');
    expect(wrapper.find('[data-testid="inclamo-refund-location"]').text()).toContain('Shop location');
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeUndefined();
  });
});

describe('AddressDialog', () => {
  it('starts from the current address and sends the new one apart from the recorded parameters', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const wrapper = await open(AddressDialog);

    expect(wrapper.find('[data-testid="inclamo-address-address1"]').element.value).toBe('1 Example Street');
    expect(wrapper.find('[data-testid="inclamo-address-first_name"]').element.value).toBe('Maya');
    expect(wrapper.find('[data-testid="inclamo-address-last_name"]').element.value).toBe('Example');

    await wrapper.find('[data-testid="inclamo-address-address1"]').setValue('2 Example Avenue');
    await wrapper.find('[data-testid="inclamo-address-zip"]').setValue('62702');
    await confirm(wrapper);

    expect(sent()).toMatchObject({ action_name: 'address', address: { address1: '2 Example Avenue', zip: '62702', city: 'Springfield', country_code: 'US' } });
    expect(sent().params).toBeUndefined();
  });

  it('starts from every field of the address, the company and a name of several words included, and sends a cleared field', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const current = { name: 'Mary Ann Example', first_name: 'Mary Ann', last_name: 'Example', company: 'Example Works', address1: '1 Example Street',
      address2: 'Floor 2', city: 'Springfield', province_code: 'IL', zip: '62701', country_code: 'US', phone: null };
    const wrapper = await open(AddressDialog, { order: order({ shipping_address: current }) });

    expect(wrapper.find('[data-testid="inclamo-address-first_name"]').element.value).toBe('Mary Ann');
    expect(wrapper.find('[data-testid="inclamo-address-last_name"]').element.value).toBe('Example');
    expect(wrapper.find('[data-testid="inclamo-address-company"]').element.value).toBe('Example Works');

    await wrapper.find('[data-testid="inclamo-address-address2"]').setValue('');
    await confirm(wrapper);

    expect(sent().address).toEqual({
      first_name: 'Mary Ann', last_name: 'Example', company: 'Example Works', address1: '1 Example Street', address2: '',
      city: 'Springfield', province_code: 'IL', zip: '62701', country_code: 'US', phone: '',
    });
  });

  it('cannot be confirmed without the street, the city and the country', async () => {
    const wrapper = await open(AddressDialog);
    await wrapper.find('[data-testid="inclamo-address-city"]').setValue('');

    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();
  });
});

describe('ReplacementDialog', () => {
  it('starts from every item, lets the agent take away, and says the customer pays nothing', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const wrapper = await open(ReplacementDialog);

    const intro = wrapper.find('[data-testid="inclamo-replacement-intro"]').text();
    expect(intro).toContain('charged nothing');
    expect(intro).toContain('Stock is taken');
    expect(wrapper.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/1"]').element.value).toBe('2');

    await wrapper.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/1"]').setValue('1');
    await wrapper.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/2"]').setValue('0');
    await confirm(wrapper);

    expect(sent()).toMatchObject({ action_name: 'replacement', params: { items: [{ line_item_id: 'gid://shopify/LineItem/1', quantity: 1 }] } });
  });

  it('offers only what the order still holds: a refunded item is not sent again', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const [mug, plate] = order().items;
    const wrapper = await open(ReplacementDialog, { order: order({ items: [{ ...mug, current_quantity: 1 }, { ...plate, current_quantity: 0 }] }) });

    expect(wrapper.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/2"]').exists()).toBe(false);
    await wrapper.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/1"]').setValue('2');
    await confirm(wrapper);
    expect(sent().params.items).toEqual([{ line_item_id: 'gid://shopify/LineItem/1', quantity: 1 }]);
  });

  it('never sends more than the original quantity, and nothing when no item is kept', async () => {
    InclamoAPI.performAction.mockResolvedValue(accepted);
    const wrapper = await open(ReplacementDialog);
    await wrapper.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/1"]').setValue('9');
    await wrapper.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/2"]').setValue('0');
    await confirm(wrapper);
    expect(sent().params.items).toEqual([{ line_item_id: 'gid://shopify/LineItem/1', quantity: 2 }]);

    const empty = await open(ReplacementDialog);
    await empty.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/1"]').setValue('0');
    await empty.find('[data-testid="inclamo-replacement-quantity-gid://shopify/LineItem/2"]').setValue('0');
    expect(empty.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();
  });
});

describe('ConnectDialog', () => {
  it('sends the domain with the client ID and secret, and reports the connection', async () => {
    InclamoAPI.connect.mockResolvedValue({ data: { connected: true } });
    const wrapper = await open(ConnectDialog);
    await wrapper.find('[data-testid="inclamo-connect-domain"]').setValue('example-store.myshopify.com');
    await wrapper.find('[data-testid="inclamo-connect-client-id"]').setValue('id');
    await wrapper.find('[data-testid="inclamo-connect-client-secret"]').setValue('secret');
    await confirm(wrapper);

    expect(InclamoAPI.connect).toHaveBeenCalledWith({ shop_domain: 'example-store.myshopify.com', client_id: 'id', client_secret: 'secret' });
    expect(wrapper.emitted('connected')).toHaveLength(1);
  });

  it('sends a legacy token instead when that kind is chosen', async () => {
    InclamoAPI.connect.mockResolvedValue({ data: { connected: true } });
    const wrapper = await open(ConnectDialog);
    await wrapper.find('[data-testid="inclamo-connect-domain"]').setValue('example-store.myshopify.com');
    await wrapper.find('[data-testid="inclamo-connect-kind-legacy_token"]').setValue();
    await wrapper.find('[data-testid="inclamo-connect-access-token"]').setValue('token');
    await confirm(wrapper);

    expect(InclamoAPI.connect).toHaveBeenCalledWith({ shop_domain: 'example-store.myshopify.com', access_token: 'token' });
  });

  it('shows what the server says when the store refuses, and saves nothing', async () => {
    InclamoAPI.connect.mockRejectedValue({ response: { data: { error: 'app_not_installed', message: 'The app must be installed on the store first.' } } });
    const wrapper = await open(ConnectDialog);
    await wrapper.find('[data-testid="inclamo-connect-domain"]').setValue('example-store.myshopify.com');
    await wrapper.find('[data-testid="inclamo-connect-client-id"]').setValue('id');
    await wrapper.find('[data-testid="inclamo-connect-client-secret"]').setValue('secret');
    await confirm(wrapper);

    expect(wrapper.find('[data-testid="inclamo-connect-error"]').text()).toBe('The app must be installed on the store first.');
    expect(wrapper.emitted('connected')).toBeUndefined();
  });

  it('shows the secret field as a password field and cannot be confirmed empty', async () => {
    const wrapper = await open(ConnectDialog);

    expect(wrapper.find('[data-testid="inclamo-connect-client-secret"]').attributes('type')).toBe('password');
    expect(wrapper.find('[data-testid="dialog-confirm"]').attributes('disabled')).toBeDefined();
  });
});

describe('OrderRolesPage', () => {
  const show = async () => {
    const wrapper = mount(OrderRolesPage, { global: { stubs } });
    await flush();
    return wrapper;
  };

  const members = [
    { user_id: 1, name: 'Ada Admin', email: 'ada@example.com', role: 'administrator', can_act: true, switchable: false, permissions: { address: true } },
    { user_id: 2, name: 'Ben Agent', email: 'ben@example.com', role: 'agent', can_act: false, switchable: true, permissions: { address: false } },
  ];

  it('lists who can act; administrators cannot be switched, agents can', async () => {
    InclamoAPI.getRoles.mockResolvedValue({ data: { members } });
    InclamoAPI.setPermission.mockResolvedValue({ data: { members: [members[0], { ...members[1], permissions: { address: true } }] } });
    const wrapper = await show();

    const adminSwitch = wrapper.find('[data-testid="inclamo-role-1"] input');
    const agentSwitch = wrapper.find('[data-testid="inclamo-role-2"] input');
    expect(adminSwitch.attributes('disabled')).toBeDefined();
    expect(adminSwitch.element.checked).toBe(true);
    expect(agentSwitch.element.checked).toBe(false);

    await agentSwitch.trigger('change');
    await flush();

    expect(InclamoAPI.setPermission).toHaveBeenCalledWith(2, 'address', true);
    expect(wrapper.find('[data-testid="inclamo-role-2"] input').element.checked).toBe(true);
  });

  it('takes the role away from an agent who has it', async () => {
    InclamoAPI.getRoles.mockResolvedValue({ data: { members: [members[0], { ...members[1], can_act: true, permissions: { address: true } }] } });
    InclamoAPI.setPermission.mockResolvedValue({ data: { members } });
    const wrapper = await show();

    await wrapper.find('[data-testid="inclamo-role-2"] input').trigger('change');
    await flush();

    expect(InclamoAPI.setPermission).toHaveBeenCalledWith(2, 'address', false);
  });

  it('says so when the list cannot be loaded', async () => {
    InclamoAPI.getRoles.mockRejectedValue(new Error('down'));
    const wrapper = await show();

    expect(wrapper.find('[data-testid="inclamo-roles-failed"]').exists()).toBe(true);
    expect(wrapper.findAll('input')).toHaveLength(0);
  });
});
