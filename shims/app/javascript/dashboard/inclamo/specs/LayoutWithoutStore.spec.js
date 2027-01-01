// The widget layout in an account without a store: the widgets about one are
// not listed, and a saved layout keeps them where they were.
import { mount } from '@vue/test-utils';
import LayoutEditor from '../widgets/LayoutEditor.vue';
import { productLayout, registry } from '../widgets/registry';
import { noteWithoutStore } from '../withoutStore';
import { flush } from './helpers';

const { route } = vi.hoisted(() => ({ route: { params: { accountId: '1' } } }));
vi.mock('vue-router', () => ({ useRoute: () => route }));
vi.mock('../api', () => ({ default: { getStatus: vi.fn(() => new Promise(() => {})) } }));

const SIDEBAR = 'conversation-sidebar';
const withSidebar = ids => ({ ...productLayout(), placements: { ...productLayout().placements, [SIDEBAR]: ids.map(id => ({ id, collapsed: false })) } });

let wrapper;
const editor = async layout => {
  wrapper = mount(LayoutEditor, { props: { modelValue: layout, 'onUpdate:modelValue': value => wrapper.setProps({ modelValue: value }) } });
  await flush();
};
const section = () => wrapper.findAll('section')[0];
const rows = () => section().findAll('li');
const listed = () => rows().map(row => row.find('span').text());
const saved = () => wrapper.props('modelValue').placements[SIDEBAR].map(entry => entry.id);
const button = (row, label) => rows()[row].findAll('button').find(one => one.attributes('aria-label') === label);

beforeEach(() => noteWithoutStore('1', true));
afterEach(() => wrapper.unmount());

describe('the widget layout of an account without a store', () => {
  it('lists the customer profile only, which has nowhere to go, and offers no widget about a store', async () => {
    await editor(productLayout());

    expect(listed()).toEqual(['Customer']);
    expect(button(0, 'Move up').element.disabled).toBe(true);
    expect(button(0, 'Move down').element.disabled).toBe(true);
    expect(section().text()).not.toContain('Orders');
    expect(section().text()).not.toContain('Purchase statistics');
    expect(section().findAll('button').some(one => one.text() === 'Add')).toBe(false);
    expect(saved()).toEqual(['customer-profile', 'purchase-statistics', 'orders']);
  });

  it('does not offer to add what a layout lacks of a store, and says a placement with nothing to list is empty', async () => {
    await editor(withSidebar(['orders']));

    expect(rows()).toHaveLength(0);
    expect(section().text()).toContain('No widgets');
    expect(section().findAll('button').filter(one => one.text() === 'Add')).toHaveLength(1);
    await section().findAll('button').at(-1).trigger('click');
    expect(listed()).toEqual(['Customer']);
    expect(saved()).toEqual(['orders', 'customer-profile']);
  });

  // A retired widget stands in for a second listed one: the sidebar has one now.
  it('moves a row past the next listed one, up, down and dragged, and leaves the hidden ones where they are', async () => {
    await editor(withSidebar(['customer-profile', 'purchase-statistics', 'orders', 'retired']));
    expect(rows()).toHaveLength(2);

    await button(0, 'Move down').trigger('click');
    expect(saved()).toEqual(['retired', 'purchase-statistics', 'orders', 'customer-profile']);
    expect(button(1, 'Move down').element.disabled).toBe(true);

    await button(1, 'Move up').trigger('click');
    expect(saved()).toEqual(['customer-profile', 'purchase-statistics', 'orders', 'retired']);

    await rows()[1].trigger('dragstart');
    await rows()[0].trigger('drop');
    expect(saved()).toEqual(['retired', 'purchase-statistics', 'orders', 'customer-profile']);
  });

  it('collapses and removes the row it is asked about', async () => {
    await editor(withSidebar(['orders', 'customer-profile', 'purchase-statistics']));

    await rows()[0].find('input').setValue(true);
    expect(wrapper.props('modelValue').placements[SIDEBAR]).toEqual([
      { id: 'orders', collapsed: false },
      { id: 'customer-profile', collapsed: true },
      { id: 'purchase-statistics', collapsed: false },
    ]);

    await rows()[0].findAll('button').at(-1).trigger('click');
    expect(saved()).toEqual(['orders', 'purchase-statistics']);
  });

  it('lists them again at their places once the account has a store', async () => {
    await editor(withSidebar(['orders', 'customer-profile', 'purchase-statistics']));
    expect(listed()).toEqual(['Customer']);

    noteWithoutStore('1', false);
    await flush();

    expect(listed()).toEqual(['Orders', 'Customer', 'Purchase statistics']);
  });
});

describe('where a widget about the store has a place', () => {
  const available = context => [...registry.values()].filter(widget => widget.placement === SIDEBAR && widget.available({ conversationId: 7, ...context })).map(widget => widget.id);

  it.each([
    ['with a store', {}, ['customer-profile', 'purchase-statistics', 'orders']],
    ['with a store, in a conversation of another platform', { platform: true }, ['customer-profile', 'purchase-statistics', 'orders']],
    ['without a store', { withoutStore: true }, ['customer-profile']],
    ['without a store, in a conversation of another platform', { withoutStore: true, platform: true }, ['customer-profile', 'orders']],
  ])('%s', (_, context, expected) => {
    expect(available(context)).toEqual(expected);
  });
});
