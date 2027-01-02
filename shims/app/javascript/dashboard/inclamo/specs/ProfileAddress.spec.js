// The profile page when a person asks for another e-mail address
// (docs/behavior/changed-address): on a hosted installation they stay signed in
// with the one they have, on any other the page is Chatwoot's.
import { flushPromises, shallowMount } from '@vue/test-utils';
import { createStore } from 'vuex';
import ProfilePage from 'dashboard/routes/dashboard/settings/profile/Index.vue';
import UserBasicDetails from 'dashboard/routes/dashboard/settings/profile/UserBasicDetails.vue';
import SectionLayout from 'dashboard/routes/dashboard/settings/account/components/SectionLayout.vue';

const alerts = vi.fn();
const signsOut = vi.fn();
vi.mock('dashboard/composables', () => ({ useAlert: (...args) => alerts(...args) }));
vi.mock('dashboard/store/utils/api.js', async original => ({ ...(await original()), clearCookiesOnLogout: () => signsOut() }));
vi.mock('dashboard/composables/useUISettings', () => ({ useUISettings: () => ({ isEditorHotKeyEnabled: () => false, updateUISettings: vi.fn() }) }));
vi.mock('dashboard/composables/useFontSize', () => ({ useFontSize: () => ({ currentFontSize: '16px', updateFontSize: vi.fn() }) }));
vi.mock('shared/composables/useBranding', () => ({ useBranding: () => ({ replaceInstallationName: text => text }) }));

const SENT = 'We sent an email to anna.new@example.test. Open its link in this browser to finish the change. Until then your old address works.';
const anna = { name: 'Anna', display_name: 'Anna', email: 'anna@example.test', avatar_url: '', message_signature: '', accounts: [] };

let updateProfile;

async function save(change, { hosted = true } = {}) {
  window.globalConfig = { INCLAMO_HOSTED: hosted };
  const store = createStore({
    getters: { getCurrentUser: () => anna, getCurrentUserID: () => 1, 'globalConfig/get': () => ({}), 'globalConfig/isOnChatwootCloud': () => false },
    actions: { updateProfile: (_, payload) => updateProfile(payload) },
  });
  const wrapper = shallowMount(ProfilePage, {
    global: { plugins: [store], mocks: { $t: key => key }, stubs: { SectionLayout }, renderStubDefaultSlot: true },
  });
  const form = wrapper.findComponent(UserBasicDetails);
  form.vm.$emit('updateUser', { name: 'Anna', displayName: 'Anna', email: anna.email, ...change });
  await flushPromises();
  return form.props('email');
}

beforeEach(() => {
  vi.resetAllMocks();
  updateProfile = vi.fn().mockResolvedValue();
});
afterEach(() => {
  delete window.globalConfig;
});

it('says that a letter was sent, signs nobody out and shows the address they still have', async () => {
  expect(await save({ email: 'anna.new@example.test' })).toBe('anna@example.test');

  expect(updateProfile.mock.calls[0][0]).toMatchObject({ email: 'anna.new@example.test' });
  expect(alerts.mock.calls).toEqual([[SENT, { duration: 15_000 }]]);
  expect(signsOut).not.toHaveBeenCalled();
});

it('says why another address is refused, and leaves what was typed', async () => {
  updateProfile.mockRejectedValue({ response: { data: { message: 'Email has already been taken' } } });

  expect(await save({ email: 'taken@example.test' })).toBe('taken@example.test');

  expect(alerts.mock.calls).toEqual([['Email has already been taken']]);
  expect(signsOut).not.toHaveBeenCalled();
});

it('is Chatwoot\'s for any other change, and on an installation without the store app', async () => {
  await save({ name: 'Anna A.' });
  expect(alerts.mock.calls).toEqual([['PROFILE_SETTINGS.UPDATE_SUCCESS']]);
  expect(signsOut).not.toHaveBeenCalled();

  await save({ email: 'anna.new@example.test' }, { hosted: false });
  expect(alerts.mock.calls[1]).toEqual(['PROFILE_SETTINGS.AFTER_EMAIL_CHANGED']);
  expect(signsOut).toHaveBeenCalledTimes(1);
});
