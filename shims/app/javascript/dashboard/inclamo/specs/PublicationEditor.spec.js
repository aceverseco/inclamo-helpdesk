import { mount } from '@vue/test-utils';
import { emitter } from 'shared/helpers/mitt';
import PublicationEditor from '../publications/PublicationEditor.vue';
import { flush } from './helpers';
import { allById, byId, choice, dialogStubs, later, openCatalogue, product, publication, refusal, startHelpdesk, teachDialog } from './publicationHelpers';

vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  return { useMapGetter: () => ref(false) };
});

const variant = (overrides = {}) => ({ id: 'gid://shopify/ProductVariant/1', title: null, sku: 'LAMP-1', price: { amount: '89.0', currency: 'EUR' }, available_for_sale: true, ...overrides });
const lamp = { ...product(), state: undefined, variants: [variant()] };
const mug = { ...product({ id: 'gid://shopify/Product/2', title: 'Blue mug', state: undefined }), variants: [variant({ sku: 'MUG-1' }), variant({ sku: 'MUG-2' })] };
const someone = { id: 5, name: 'Maya Example' };

let helpdesk;
let wrapper;
let toasts;

// In Chatwoot's own dialog: its form is what Enter submits.
const open = async (props = {}) => {
  wrapper = mount(PublicationEditor, { props: { publication: publication('1'), catalogue: openCatalogue, ...props }, global: { stubs: dialogStubs }, attachTo: document.body });
  wrapper.vm.open();
  await flush();
  return wrapper;
};
const isOpen = () => wrapper.find('dialog').element.open;
const click = async id => {
  await byId(wrapper, id).trigger('click');
  await flush();
};
// The same, and a second passes: enough to read what came of it.
const clickAndRead = async id => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
  await byId(wrapper, id).trigger('click');
  await vi.advanceTimersByTimeAsync(1_000);
  vi.useRealTimers();
  await flush();
};
// Reka's tabs answer to the press, not to the click after it.
const turnTo = async kind => {
  await byId(wrapper, `publication-kind-${kind}`).trigger('mousedown', { button: 0 });
  await flush();
};
const search = async text => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
  await byId(wrapper, 'inclamo-product-query').setValue(text);
  await vi.advanceTimersByTimeAsync(350);
  vi.useRealTimers();
  await flush();
};
const writeLink = async url => {
  await turnTo('link');
  await byId(wrapper, 'publication-url').setValue(url);
};

beforeEach(() => {
  teachDialog();
  helpdesk = startHelpdesk();
  helpdesk.binding.mockResolvedValue({ data: { binding: choice() } });
  helpdesk.products.mockResolvedValue({ data: { products: [lamp, mug], page: { has_more: false, cursor: null } } });
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  vi.unstubAllGlobals();
});

describe('the editor of a publication', () => {
  it('shows the publication beside the choice, under a name a screen reader can say', async () => {
    await open({ publication: publication('1', { caption: 'First line\nand the rest of a long caption' }) });

    const editor = byId(wrapper, 'publication-editor');
    expect(editor.text()).toContain('First line\nand the rest of a long caption');
    expect(editor.text()).toContain('Example Lamps');
    expect(editor.text()).toContain('The choice applies to the whole publication. Saving sends nothing to anyone.');
    const name = wrapper.find('dialog').attributes('aria-labelledby');
    expect(wrapper.find(`#${name}`).text()).toBe('Publication settings');
  });

  it('asks for the choice again on opening, and tells the list what it is now', async () => {
    const now = choice({ revision: 4, url: 'https://shop.example.com/now' });
    helpdesk.binding.mockResolvedValue({ data: { binding: now } });
    const shown = publication('1', { binding: choice({ revision: 2, product: product() }) });
    await open({ publication: shown });

    expect(helpdesk.binding).toHaveBeenCalledWith({ publication: 'ref-1' });
    expect(byId(wrapper, 'publication-kind-link').attributes('aria-selected')).toBe('true');
    expect(byId(wrapper, 'publication-url').element.value).toBe('https://shop.example.com/now');
    expect(wrapper.emitted('changed')).toEqual([[shown, now]]);
  });

  it('saves nothing before the current choice is known, and reads it again when asked to', async () => {
    helpdesk.binding.mockRejectedValueOnce(refusal(500));
    await open();
    expect(byId(wrapper, 'publication-error').text()).toContain('Try again');
    expect(byId(wrapper, 'publication-kind-product').exists()).toBe(false);
    await click('publication-save');
    expect(helpdesk.writes()).toEqual([]);
    expect(byId(wrapper, 'publication-error').text()).toContain('That did not work');

    await byId(wrapper, 'publication-error').find('button').trigger('click');
    await flush();
    expect(byId(wrapper, 'publication-error').exists()).toBe(false);
    expect(byId(wrapper, 'publication-kind-product').attributes('aria-selected')).toBe('true');
  });

  it('has two tabs, a product and a link, each with its own controls and reached by the arrows', async () => {
    await open();
    const [first, second] = wrapper.findAll('[role="tablist"] [role="tab"]');

    expect([first.text(), second.text()]).toEqual(['Shopify product', 'Link']);
    expect(byId(wrapper, 'inclamo-product-query').exists()).toBe(true);
    expect(byId(wrapper, 'publication-url').exists()).toBe(false);

    first.element.focus();
    await first.trigger('keydown', { key: 'ArrowRight' });
    await flush();
    expect(document.activeElement).toBe(second.element);
    expect(second.attributes('aria-selected')).toBe('true');
    expect(byId(wrapper, 'publication-url').exists()).toBe(true);
    expect(byId(wrapper, 'inclamo-product-query').exists()).toBe(false);
  });

  it('saves a product found in the catalogue with one write and nothing else', async () => {
    const saved = choice({ revision: 1, product: product() });
    helpdesk.axios.put.mockResolvedValue({ data: { binding: saved } });
    await open();
    await search('lamp');
    expect(helpdesk.products).toHaveBeenCalledWith({ source: 'facebook:10', query: 'lamp', after: undefined });

    await allById(wrapper, 'inclamo-product-choice')[0].trigger('click');
    expect(byId(wrapper, 'publication-chosen').text()).toContain('Brass lamp');
    expect(allById(wrapper, 'inclamo-product-choice').map(one => one.attributes('aria-pressed'))).toEqual(['true', 'false']);
    expect(helpdesk.writes()).toEqual([]);

    await click('publication-save');
    expect(helpdesk.writes()).toEqual([['put', 'meta/binding', { publication: 'ref-1', revision: 0, product_id: 'gid://shopify/Product/1' }]]);
    expect(isOpen()).toBe(false);
    expect(wrapper.emitted('changed').at(-1)[1]).toEqual(saved);
    expect(wrapper.emitted('close')).toHaveLength(1);
    expect(toasts).toEqual(['Saved. Nothing was sent to anyone.']);
  });

  it('saves a link, without the spaces around it, in place of a product', async () => {
    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 3, product: product() }) } });
    helpdesk.axios.put.mockResolvedValue({ data: { binding: choice({ revision: 4, url: 'https://shop.example.com/sale' }) } });
    await open();
    await writeLink('  https://shop.example.com/sale ');
    await wrapper.find('form').trigger('submit');
    await flush();

    expect(helpdesk.writes()).toEqual([['put', 'meta/binding', { publication: 'ref-1', revision: 3, url: 'https://shop.example.com/sale' }]]);
    expect(isOpen()).toBe(false);
  });

  // Characters nobody sees, common in text copied from messengers, and a full
  // stop of another alphabet: the browser reads past them, the helpdesk may not.
  it.each(['https://shop.example.com\u200b/sale', 'https://shop.exa\u00admple.com/sale', 'https://shop。example.com/sale'])('sends the address the browser read out of %j', async pasted => {
    helpdesk.axios.put.mockResolvedValue({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/sale' }) } });
    await open();
    await writeLink(pasted);
    await click('publication-save');

    expect(helpdesk.axios.put.mock.calls[0][1].url).toBe('https://shop.example.com/sale');
  });

  it('sends one write however often Save is pressed', async () => {
    const answered = later();
    helpdesk.axios.put.mockReturnValue(answered.promise);
    await open();
    await writeLink('https://shop.example.com/sale');
    await click('publication-save');
    expect(byId(wrapper, 'publication-save').text()).toBe('Saving…');
    expect(byId(wrapper, 'publication-save').attributes('aria-disabled')).toBe('true');
    await click('publication-save');
    expect(helpdesk.axios.put).toHaveBeenCalledTimes(1);

    answered.resolve({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/sale' }) } });
    await flush();
    expect(isOpen()).toBe(false);
  });

  it('lets nothing be changed in the dialog while a save is on its way: it would be lost', async () => {
    const answered = later();
    helpdesk.axios.put.mockReturnValue(answered.promise);
    await open();
    await writeLink('https://shop.example.com/typo');
    const tabs = () => ['product', 'link'].map(kind => byId(wrapper, `publication-kind-${kind}`).element.disabled);
    expect([byId(wrapper, 'publication-url').element.readOnly, ...tabs()]).toEqual([false, false, false]);
    await click('publication-save');
    // Read-only, not disabled: the keyboard's focus stays in the field after Enter.
    expect([byId(wrapper, 'publication-url').element.readOnly, ...tabs()]).toEqual([true, true, true]);
    expect(byId(wrapper, 'publication-url').element.disabled).toBe(false);

    answered.reject(refusal(500));
    await flush();
    expect([byId(wrapper, 'publication-url').element.readOnly, ...tabs()]).toEqual([false, false, false]);
  });

  it('lets no other product be chosen while a save is on its way', async () => {
    helpdesk.axios.put.mockReturnValue(later().promise);
    await open();
    await search('lamp');
    const [first, second] = allById(wrapper, 'inclamo-product-choice');
    await first.trigger('click');
    await click('publication-save');
    await second.trigger('click');

    expect(second.element.disabled).toBe(true);
    expect(byId(wrapper, 'inclamo-product-query').element.disabled).toBe(true);
    expect(byId(wrapper, 'publication-chosen').text()).toContain('Brass lamp');
  });

  it('explains what is wrong with a choice instead of sending it', async () => {
    await open();
    await click('publication-save');
    expect(byId(wrapper, 'publication-error').attributes('role')).toBe('alert');
    expect(byId(wrapper, 'publication-error').text()).toContain('Choose a product from the catalogue');

    await writeLink('shop.example.com/sale');
    expect(byId(wrapper, 'publication-error').exists()).toBe(false);
    await click('publication-save');
    expect(byId(wrapper, 'publication-error').text()).toContain('https://');
    expect(byId(wrapper, 'publication-url').attributes('aria-invalid')).toBe('true');
    expect(byId(wrapper, 'publication-url').attributes('aria-describedby').split(' ')).toContain(byId(wrapper, 'publication-error').attributes('id'));

    await byId(wrapper, 'publication-url').setValue('https://user:secret@shop.example.com');
    await click('publication-save');
    expect(byId(wrapper, 'publication-error').text()).toContain('password');
    expect(helpdesk.writes()).toEqual([]);
    expect(isOpen()).toBe(true);
  });

  it.each([
    [422, { error: 'product_unavailable' }, 'not on sale'],
    [422, { error: 'product_not_found' }, 'does not have this product'],
    [422, { error: 'invalid_url' }, 'full address'],
    [404, { error: 'publication_not_found' }, 'no longer available to you'],
    [404, { error: 'not_connected' }, 'No Shopify store is connected'],
    [502, { error: 'store_unreachable' }, 'The store did not answer'],
    [500, {}, 'Try again'],
  ])('says why the helpdesk refused (%i %o) and keeps what was entered', async (status, data, words) => {
    helpdesk.axios.put.mockRejectedValue(refusal(status, data));
    await open();
    await writeLink('https://shop.example.com/sale');
    await click('publication-save');

    expect(byId(wrapper, 'publication-error').text()).toContain(words);
    expect(byId(wrapper, 'publication-url').element.value).toBe('https://shop.example.com/sale');
    expect(isOpen()).toBe(true);
    expect(byId(wrapper, 'publication-save').attributes('aria-disabled')).toBe('false');
  });

  it('removes the choice, which is offered only when there is one', async () => {
    await open();
    expect(byId(wrapper, 'publication-remove').exists()).toBe(false);
    wrapper.unmount();

    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 6, product: product() }) } });
    helpdesk.axios.delete.mockResolvedValue({ data: { binding: choice({ revision: 7 }) } });
    await open();
    byId(wrapper, 'publication-remove').trigger('click');
    await click('publication-remove');

    expect(helpdesk.writes()).toEqual([['delete', 'meta/binding', { params: { publication: 'ref-1', revision: 6 } }]]);
    expect(wrapper.emitted('changed').at(-1)[1]).toEqual(choice({ revision: 7 }));
    expect(isOpen()).toBe(false);
  });

  it('shows what someone else has chosen meanwhile, and replaces it only when asked again', async () => {
    const theirs = choice({ revision: 2, url: 'https://shop.example.com/theirs', updated_by: someone });
    helpdesk.axios.put.mockRejectedValueOnce(refusal(409, { error: 'binding_conflict', binding: theirs }));
    await open();
    await writeLink('https://shop.example.com/mine');
    await clickAndRead('publication-save');

    const conflict = byId(wrapper, 'publication-conflict');
    expect(conflict.attributes('role')).toBe('alert');
    expect(conflict.text()).toContain('Maya Example');
    expect(conflict.text()).toContain('shop.example.com/theirs');
    expect(helpdesk.axios.put).toHaveBeenCalledTimes(1);
    expect(byId(wrapper, 'publication-url').element.value).toBe('https://shop.example.com/mine');
    expect(wrapper.emitted('changed').at(-1)[1]).toEqual(theirs);
    expect(isOpen()).toBe(true);

    helpdesk.axios.put.mockResolvedValueOnce({ data: { binding: choice({ revision: 3, url: 'https://shop.example.com/mine' }) } });
    await click('publication-save');
    expect(helpdesk.axios.put.mock.calls.at(-1)[1]).toEqual({ publication: 'ref-1', revision: 2, url: 'https://shop.example.com/mine' });
    expect(isOpen()).toBe(false);
  });

  it.each([
    ['save', 'put'],
    ['remove', 'delete'],
  ])('does not take the second press of a double click for a wish to replace it (%s)', async (action, method) => {
    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/old' }) } });
    helpdesk.axios[method].mockRejectedValue(refusal(409, { error: 'binding_conflict', binding: choice({ revision: 2, url: 'https://shop.example.com/theirs' }) }));
    await open();
    await click(`publication-${action}`);
    expect(byId(wrapper, 'publication-conflict').exists()).toBe(true);
    expect(byId(wrapper, 'publication-save').attributes('aria-disabled')).toBe('true');
    await click('publication-save');
    await click('publication-remove');

    expect(helpdesk.writes()).toHaveLength(1);
    expect(isOpen()).toBe(true);
  });

  it('says so when someone else has removed what is to be replaced', async () => {
    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/old' }) } });
    helpdesk.axios.put.mockRejectedValue(refusal(409, { error: 'binding_conflict', binding: choice({ revision: 2 }) }));
    await open();
    await writeLink('https://shop.example.com/mine');
    await click('publication-save');

    expect(byId(wrapper, 'publication-conflict').text()).toContain('Someone else');
    expect(byId(wrapper, 'publication-conflict').text()).toContain('nothing is chosen');
    expect(byId(wrapper, 'publication-remove').exists()).toBe(false);
  });

  it('takes a choice someone else has removed first for removed', async () => {
    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/old' }) } });
    helpdesk.axios.delete.mockRejectedValue(refusal(409, { error: 'binding_conflict', binding: choice({ revision: 2 }) }));
    await open();
    await click('publication-remove');

    expect(isOpen()).toBe(false);
    expect(wrapper.emitted('changed').at(-1)[1]).toEqual(choice({ revision: 2 }));
    expect(wrapper.emitted('close')).toHaveLength(1);
    expect(toasts).toEqual(['The choice was removed. Nothing was sent to anyone.']);
  });

  it('tells a member who has lost the account meanwhile so, not that the store is silent', async () => {
    helpdesk.products.mockRejectedValue(refusal(404, { error: 'source_not_found' }));
    await open();
    await search('lamp');

    expect(byId(wrapper, 'inclamo-product-problem').text()).toContain('no longer available to you');
  });

  it('explains a catalogue that cannot be searched, and still saves a link', async () => {
    helpdesk.axios.put.mockResolvedValue({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/a' }) } });
    await open({ catalogue: { available: false, error: 'missing_scope', missing_scopes: ['read_products'] } });

    expect(byId(wrapper, 'publication-catalogue-problem').text()).toContain('read_products');
    expect(byId(wrapper, 'publication-catalogue-problem').text()).toContain('You can still save a link.');
    expect(byId(wrapper, 'inclamo-product-query').exists()).toBe(false);
    await writeLink('https://shop.example.com/a');
    await click('publication-save');
    expect(helpdesk.axios.put).toHaveBeenCalledTimes(1);
    expect(isOpen()).toBe(false);
  });

  it('does not take Enter in the search for a wish to save', async () => {
    await open();
    await byId(wrapper, 'inclamo-product-query').setValue('lamp');
    const enter = new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true });
    byId(wrapper, 'inclamo-product-query').element.dispatchEvent(enter);
    await flush();

    // A prevented Enter does not submit the form around the field.
    expect(enter.defaultPrevented).toBe(true);
    expect(helpdesk.products).toHaveBeenCalledTimes(1);
    expect(helpdesk.writes()).toEqual([]);
    expect(byId(wrapper, 'publication-save').attributes('type')).toBe('submit');
    expect(wrapper.findAll('form button:not([type="button"])')).toHaveLength(1);
  });

  it('starts anew on every opening: an answer meant for the closed one is dropped', async () => {
    const first = later();
    helpdesk.binding.mockReturnValueOnce(first.promise);
    await open();
    await click('publication-cancel');
    expect(wrapper.emitted('close')).toHaveLength(1);

    await wrapper.setProps({ publication: publication('2') });
    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 8, url: 'https://shop.example.com/second' }) } });
    wrapper.vm.open();
    await flush();
    first.resolve({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/first' }) } });
    await flush();

    expect(byId(wrapper, 'publication-url').element.value).toBe('https://shop.example.com/second');
    expect(wrapper.emitted('changed')).toHaveLength(1);
  });

  it('tells a person who has closed the dialog that their change was not saved', async () => {
    const answered = later();
    helpdesk.axios.put.mockReturnValue(answered.promise);
    await open();
    await writeLink('https://shop.example.com/mine');
    await click('publication-save');
    await click('publication-cancel');
    answered.reject(refusal(500));
    await flush();

    expect(toasts).toEqual(['The change to the publication was not saved. Open it again to check.']);
  });

  it.each([
    ['refused', answered => answered.reject(refusal(409, { error: 'binding_conflict', binding: choice({ revision: 2 }) })), 'The change to the publication was not saved. Open it again to check.'],
    ['saved', answered => answered.resolve({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/mine' }) } }), 'Saved. Nothing was sent to anyone.'],
  ])('tells a person who has left the page that their change was %s', async (_, answer, words) => {
    const answered = later();
    helpdesk.axios.put.mockReturnValue(answered.promise);
    await open();
    await writeLink('https://shop.example.com/mine');
    await click('publication-save');
    wrapper.unmount();
    answer(answered);
    await flush();

    expect(toasts).toEqual([words]);
  });
});

// It has no catalogue to choose from, and nothing here sends it to connect one.
describe('the editor in an account without a store', () => {
  const withoutStore = { withoutStore: true, catalogue: { available: false, error: 'not_connected', missing_scopes: [] } };

  it('offers a link and nothing else, and speaks of no store', async () => {
    const saved = choice({ revision: 1, url: 'https://shop.example.com/sale' });
    helpdesk.axios.put.mockResolvedValue({ data: { binding: saved } });
    await open(withoutStore);

    expect(wrapper.findAll('[role="tab"], [role="tabpanel"]')).toEqual([]);
    expect(['publication-kind-product', 'inclamo-product-query', 'publication-catalogue-problem'].filter(id => byId(wrapper, id).exists())).toEqual([]);
    expect(byId(wrapper, 'publication-editor').text()).not.toMatch(/shopify|store|administrator/i);
    expect(wrapper.find('label[for="inclamo-publication-url"]').text()).toBe('Link to a product or collection');

    await byId(wrapper, 'publication-url').setValue(' https://shop.example.com/sale ');
    await wrapper.find('form').trigger('submit');
    await flush();
    expect(helpdesk.writes()).toEqual([['put', 'meta/binding', { publication: 'ref-1', revision: 0, url: 'https://shop.example.com/sale' }]]);
    expect(helpdesk.products).not.toHaveBeenCalled();
    expect(isOpen()).toBe(false);
  });

  it('explains what is wrong with the address, and asks for no product', async () => {
    await open(withoutStore);
    await click('publication-save');

    expect(byId(wrapper, 'publication-error').text()).toBe('Enter the full address, starting with https:// or http://, without spaces.');
    expect(byId(wrapper, 'publication-url').attributes('aria-invalid')).toBe('true');
    expect(helpdesk.writes()).toEqual([]);
    await byId(wrapper, 'publication-url').setValue('h');
    expect(byId(wrapper, 'publication-error').exists()).toBe(false);
  });

  it('shows a product that was chosen while there was a store, to be replaced or removed', async () => {
    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 4, product: product({ state: 'unknown' }) }) } });
    helpdesk.axios.put.mockResolvedValue({ data: { binding: choice({ revision: 5, url: 'https://shop.example.com/sale' }) } });
    await open(withoutStore);
    expect(byId(wrapper, 'publication-chosen').text()).toContain('Brass lamp');
    expect(byId(wrapper, 'publication-remove').exists()).toBe(true);

    await byId(wrapper, 'publication-url').setValue('https://shop.example.com/sale');
    await click('publication-save');
    expect(helpdesk.writes()).toEqual([['put', 'meta/binding', { publication: 'ref-1', revision: 4, url: 'https://shop.example.com/sale' }]]);
  });

  it('is what it turns to when the helpdesk says so while it is open', async () => {
    await open({ catalogue: withoutStore.catalogue });
    expect(byId(wrapper, 'publication-catalogue-problem').exists()).toBe(true);

    await wrapper.setProps({ withoutStore: true });
    expect(byId(wrapper, 'publication-catalogue-problem').exists()).toBe(false);
    await byId(wrapper, 'publication-url').setValue('https://shop.example.com/sale');
    await click('publication-save');
    expect(helpdesk.writes()).toHaveLength(1);
  });
});
