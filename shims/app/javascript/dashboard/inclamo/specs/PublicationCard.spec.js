import { mount } from '@vue/test-utils';
import PublicationCard from '../publications/PublicationCard.vue';
import { byId, choice, product, publication } from './publicationHelpers';

const show = overrides => mount(PublicationCard, { props: { publication: publication('1', overrides) } });

describe('the card of a publication', () => {
  it('shows the network, caption, account, date and the original, and offers a choice', () => {
    const wrapper = show({ caption: 'The brass lamp is back' });
    const card = byId(wrapper, 'publication-card');

    expect(card.attributes()).toMatchObject({ 'data-publication': 'facebook:10/1', 'data-binding': 'unbound' });
    expect(card.text()).toContain('Facebook');
    expect(card.text()).toContain('The brass lamp is back');
    expect(card.text()).toContain('Example Lamps');
    expect(card.find('time').text()).toBe('Dec 1, 2026');
    expect(byId(wrapper, 'publication-original').attributes()).toMatchObject({ href: 'https://www.facebook.com/1', target: '_blank', rel: 'noopener noreferrer' });
    expect(byId(wrapper, 'publication-bind').text()).toContain('Product or link');
  });

  it('offers a link only in an account without a store', () => {
    const wrapper = mount(PublicationCard, { props: { publication: publication('1', { caption: 'Our lamps' }), withoutStore: true } });

    expect(byId(wrapper, 'publication-bind').text()).toContain('Link');
    expect(byId(wrapper, 'publication-open').attributes('aria-label')).toBe('Choose a link for “Our lamps”');
    expect(byId(wrapper, 'publication-card').text()).not.toContain('roduct');
  });

  it('shows the bound product with its picture', () => {
    const wrapper = show({ binding: choice({ revision: 1, product: product() }) });

    expect(byId(wrapper, 'publication-card').attributes('data-binding')).toBe('product');
    expect(byId(wrapper, 'publication-bind').text()).toContain('Brass lamp');
    expect(byId(wrapper, 'publication-bind').find('img').attributes('src')).toBe('https://cdn.example.com/lamp.jpg');
    expect(byId(wrapper, 'publication-bind').text()).not.toContain('store');
  });

  it('shows a bound link the way a person reads it', () => {
    const wrapper = show({ binding: choice({ revision: 1, url: 'https://shop.example.com/%D0%BB%D0%B0%D0%BC%D0%BF%D0%B0' }) });

    expect(byId(wrapper, 'publication-card').attributes('data-binding')).toBe('link');
    expect(byId(wrapper, 'publication-bind').text()).toContain('shop.example.com/лампа');
  });

  it.each([
    ['missing', 'Not found in the connected store'],
    ['unknown', 'Store details are unavailable now'],
    ['inactive', 'Not on sale in the store'],
  ])('stays bound to a product that is %s, and says so', (state, words) => {
    const wrapper = show({ binding: choice({ revision: 1, product: product({ title: null, image_url: null, state }) }) });

    expect(byId(wrapper, 'publication-card').attributes('data-binding')).toBe('product');
    expect(byId(wrapper, 'publication-bind').text()).toContain('Product');
    expect(byId(wrapper, 'publication-bind').text()).toContain(words);
  });

  it('opens the editor from the picture and from the choice, each named after the publication', async () => {
    const wrapper = show({ caption: 'The brass lamp is back' });

    expect(byId(wrapper, 'publication-open').attributes('aria-label')).toContain('The brass lamp is back');
    expect(byId(wrapper, 'publication-bind').text()).toContain('The brass lamp is back');
    await byId(wrapper, 'publication-open').trigger('click');
    await byId(wrapper, 'publication-bind').trigger('click');
    expect(wrapper.emitted('edit')).toHaveLength(2);
  });

  it('shows a Reel Meta has not given a post id, explains it, and offers no choice', () => {
    const wrapper = show({ type: 'reel', bindable: false, ref: null });

    expect(wrapper.text()).toContain('Reel');
    expect(wrapper.text()).toContain('nothing can be chosen for it');
    expect(byId(wrapper, 'publication-bind').exists()).toBe(false);
    expect(byId(wrapper, 'publication-open').exists()).toBe(false);
    expect(byId(wrapper, 'publication-preview').exists()).toBe(true);
    expect(byId(wrapper, 'publication-original').exists()).toBe(true);
  });

  it('has words for a publication without a caption, a picture or a link', () => {
    const wrapper = show({ caption: null, preview_url: null, permalink: null });

    expect(wrapper.text()).toContain('No caption');
    expect(byId(wrapper, 'publication-placeholder').text()).toBe('No picture');
    expect(byId(wrapper, 'publication-original').exists()).toBe(false);
  });

  it('puts a placeholder where the picture no longer loads, until the publication is read again', async () => {
    const wrapper = show();
    expect(byId(wrapper, 'publication-preview').attributes('referrerpolicy')).toBe('no-referrer');

    await byId(wrapper, 'publication-preview').trigger('error');
    expect(byId(wrapper, 'publication-preview').exists()).toBe(false);
    expect(byId(wrapper, 'publication-placeholder').exists()).toBe(true);

    await wrapper.setProps({ publication: publication('1', { preview_url: 'https://pictures.example.com/new.jpg' }) });
    expect(byId(wrapper, 'publication-preview').attributes('src')).toBe('https://pictures.example.com/new.jpg');
  });
});
