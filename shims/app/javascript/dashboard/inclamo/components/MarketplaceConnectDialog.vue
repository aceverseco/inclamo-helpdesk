<script setup>
// Asks for the key of a shop on a marketplace: of a new shop, or another one
// for a shop of the list. The form is made of the fields the platform names, so
// a new platform needs no code here. What is typed lives as long as the dialog
// is open: a refused key can be corrected, a closed dialog forgets it.
import { computed, nextTick, onDeactivated, reactive, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useAlert } from 'dashboard/composables';
import { Button } from '../ui/button';
import { Input } from '../ui/input';
import { counterpartText, dayField, explain, fieldLabel, keyAction, keyFields, marketplacesApi, platformName } from '../marketplaces';
import { has, t } from '../i18n';

const props = defineProps({
  platforms: { type: Array, required: true },
});
// done: with the connection and what came of it, 'connected' or 'changed';
// unsure: the helpdesk did not say whether anything changed.
const emit = defineEmits(['done', 'unsure']);

const TITLE_ID = 'inclamo-marketplaces-dialog-title';
const ERROR_ID = 'inclamo-marketplaces-error';
const HINT_ID = 'inclamo-marketplaces-hint';
const ALSO_ID = 'inclamo-marketplaces-also';
const KEEP_ID = 'inclamo-marketplaces-keep-key';
const DAY_HINT_ID = 'inclamo-marketplaces-day-hint';
const idOf = name => `inclamo-marketplaces-field-${name}`;
// The one day of a form, whatever the platform calls it.
const DAY = 'credential_expires_on';
// Which field a refusal is about; the others leave the focus on the button.
const ABOUT_THE_KEY = ['key_refused', 'another_shop'];
// The refusal of these names the field itself.
const ABOUT_A_FIELD = ['field_missing', 'day_impossible'];

const dialog = ref(null);
const frame = ref(null);
// The shop that gets another key; null: a new shop.
const shop = ref(null);
const form = reactive({ platform: '', name: '', credentials: {}, day: null });
const saving = ref(false);
const problem = ref({ text: '', field: '' });
// One opening of the dialog: what arrives after it was closed no longer touches it.
let opening = null;

const offered = computed(() => props.platforms.filter(platform => platform.offered));
const platform = computed(() => props.platforms.find(({ key }) => key === form.platform));
const fields = computed(() => keyFields(platform.value));
const dayAsked = computed(() => dayField(platform.value));
const connected = computed(() => shop.value?.status === 'connected');
// Such a shop may get a new date alone and keep its key.
const keyMayStay = computed(() => connected.value && Boolean(dayAsked.value));
const entered = computed(() =>
  Object.fromEntries(fields.value.map(({ name }) => [name, (form.credentials[name] || '').trim()]).filter(([, value]) => value))
);
const keyEntered = computed(() => Object.keys(entered.value).length > 0);
const presentDay = computed(() => (connected.value && shop.value.credential_expires_on) || '');
// The present day stands while the present key does. It goes as soon as another
// key is typed, unless the administrator has set it: else the page would warn
// of the old key's end.
const day = computed({
  get: () => form.day ?? (keyEntered.value ? '' : presentDay.value),
  set: value => {
    form.day = value;
  },
});
// Where the key is made there, and what else it brings.
const hintOf = part => {
  const key = `MARKETPLACES.PLATFORMS.${form.platform}.${part}`;
  return has(key) ? t(key) : '';
};
const place = computed(() => hintOf('KEY_PLACE'));
const also = computed(() => hintOf('KEY_ALSO'));
// How the platform's cabinet calls the day the key ends.
const dayNote = computed(() => hintOf('DAY_NOTE'));
const title = computed(() =>
  shop.value ? t('MARKETPLACES.FORM.KEY_OF', { action: keyAction(shop.value, platform.value), shop: shop.value.name }) : t('MARKETPLACES.CONNECT')
);
const submitLabel = computed(() => {
  if (saving.value) return t(keyEntered.value ? 'MARKETPLACES.FORM.CHECKING' : 'MARKETPLACES.FORM.SAVING');
  return t(connected.value ? 'MARKETPLACES.FORM.SAVE' : 'MARKETPLACES.FORM.SUBMIT');
});

const label = field => (field.required ? fieldLabel(platform.value, field.name) : t('MARKETPLACES.OPTIONAL', { field: fieldLabel(platform.value, field.name) }));
const describedBy = (name, ...hints) => [problem.value.field === name && ERROR_ID, ...hints].filter(Boolean).join(' ') || undefined;

const focusOn = name => frame.value?.querySelector(`[id="${idOf(name)}"]`)?.focus();
const show = async (text, field = '') => {
  problem.value = { text, field };
  await nextTick();
  if (field) focusOn(field);
};
const forgive = () => {
  problem.value = { text: '', field: '' };
};

const choosePlatform = key => {
  // The key and its day are of the platform they were typed for; the name is the shop's.
  Object.assign(form, { platform: key, credentials: {}, day: null });
  forgive();
};

const forget = () => {
  opening = null;
  saving.value = false;
  form.name = '';
  choosePlatform('');
};
const open = async (connection = null) => {
  forget();
  opening = {};
  shop.value = connection;
  choosePlatform(connection?.platform || offered.value[0]?.key || '');
  dialog.value.open();
  await nextTick();
  // Chatwoot's dialog has no name of its own for a screen reader.
  frame.value?.closest('dialog')?.setAttribute('aria-labelledby', TITLE_ID);
  if (connection) focusOn(fields.value[0]?.name);
  else focusOn(offered.value.length > 1 ? 'platform' : 'name');
};
// Nothing to close once the page is gone.
const close = () => dialog.value?.close();
// The settings frame keeps a page it has left, and would leave the dialog open.
onDeactivated(() => opening && close());

// The first field that is needed and empty.
const lacking = onlyDay => {
  if (!shop.value && !form.name.trim()) return 'name';
  const empty = !onlyDay && fields.value.find(field => field.required && !entered.value[field.name]);
  if (empty) return empty.name;
  return dayAsked.value?.required && !day.value ? DAY : '';
};
const request = () => {
  const until = dayAsked.value ? { [DAY]: day.value || null } : {};
  if (!keyEntered.value) return marketplacesApi.replaceKey(shop.value.id, until);
  const key = { credentials: entered.value, ...until };
  return shop.value ? marketplacesApi.replaceKey(shop.value.id, key) : marketplacesApi.connect({ platform: form.platform, name: form.name.trim(), ...key });
};

const submit = async () => {
  if (saving.value) return;
  const onlyDay = keyMayStay.value && !keyEntered.value;
  if (onlyDay && day.value === presentDay.value) {
    show(t('MARKETPLACES.FORM.NOTHING_ENTERED'), fields.value[0]?.name);
    return;
  }
  const empty = lacking(onlyDay);
  if (empty) {
    show(t('MARKETPLACES.ERRORS.field_missing', { field: fieldLabel(platform.value, empty) }), empty);
    return;
  }

  const asked = opening;
  const about = platform.value;
  const outcome = connected.value ? 'changed' : 'connected';
  forgive();
  saving.value = true;
  try {
    const { data } = await request();
    if (asked === opening) close();
    emit('done', data, outcome);
  } catch (failure) {
    const { error, field } = failure.response?.data || {};
    if (!has(`MARKETPLACES.ERRORS.${error}`)) emit('unsure');
    // Whoever has left the dialog is told where they are.
    if (asked !== opening) useAlert(explain(failure, about));
    else if (ABOUT_A_FIELD.includes(error)) show(explain(failure, about), field === dayAsked.value?.name ? DAY : field);
    else show(explain(failure, about), ABOUT_THE_KEY.includes(error) ? fields.value[0]?.name : '');
  } finally {
    if (asked === opening) saving.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog ref="dialog" :show-cancel-button="false" :show-confirm-button="false" @confirm="submit" @close="forget">
    <!-- Edge to edge inside Chatwoot's dialog: the buttons stay in view while the rest scrolls. -->
    <div ref="frame" class="-m-6 flex max-h-[calc(100dvh-3rem)] flex-col text-sm text-n-slate-12" data-testid="inclamo-marketplaces-dialog">
      <header class="flex shrink-0 items-center justify-between gap-3 border-b border-n-weak px-5 py-3.5">
        <h3 :id="TITLE_ID" class="m-0 min-w-0 break-words text-base font-semibold">{{ title }}</h3>
        <Button type="button" variant="ghost" size="icon-sm" :title="t('DIALOG.CLOSE')" :aria-label="t('DIALOG.CLOSE')" data-testid="inclamo-marketplaces-close" @click="close">
          <span class="i-lucide-x size-4" aria-hidden="true" />
        </Button>
      </header>

      <div class="flex min-h-0 flex-1 flex-col gap-5 overflow-y-auto p-5" @input="forgive">
        <template v-if="!shop">
          <div class="flex flex-col gap-1.5">
            <template v-if="offered.length > 1">
              <label :for="idOf('platform')" class="!mb-0">{{ fieldLabel(platform, 'platform') }}</label>
              <select :id="idOf('platform')" :value="form.platform" class="!mb-0" data-testid="inclamo-marketplaces-platform" @change="choosePlatform($event.target.value)">
                <option v-for="one in offered" :key="one.key" :value="one.key">{{ platformName(one) }}</option>
              </select>
            </template>
            <p v-else class="mb-0 font-medium" data-testid="inclamo-marketplaces-platform-name">{{ platformName(platform) }}</p>
            <p v-if="platform" class="mb-0 text-n-slate-11" data-testid="inclamo-marketplaces-form-counterpart">{{ counterpartText(platform) }}</p>
          </div>
          <div class="flex flex-col gap-1.5">
            <label :for="idOf('name')" class="!mb-0">{{ fieldLabel(platform, 'name') }}</label>
            <Input
              :id="idOf('name')"
              v-model="form.name"
              type="text"
              autocomplete="off"
              aria-required="true"
              :aria-invalid="problem.field === 'name'"
              :aria-describedby="describedBy('name')"
              data-testid="inclamo-marketplaces-field-name"
            />
          </div>
        </template>

        <div v-for="(field, index) in fields" :key="`${form.platform}-${field.name}`" class="flex flex-col gap-1.5">
          <label :for="idOf(field.name)" class="!mb-0">{{ label(field) }}</label>
          <Input
            :id="idOf(field.name)"
            v-model="form.credentials[field.name]"
            :type="field.secret ? 'password' : 'text'"
            autocomplete="off"
            autocapitalize="off"
            spellcheck="false"
            :aria-required="field.required && !keyMayStay"
            :aria-invalid="problem.field === field.name"
            :aria-describedby="describedBy(field.name, index === 0 && keyMayStay && KEEP_ID, index === 0 && place && HINT_ID, index === 0 && also && ALSO_ID)"
            :data-testid="`inclamo-marketplaces-field-${field.name}`"
          />
          <template v-if="index === 0">
            <p v-if="keyMayStay" :id="KEEP_ID" class="mb-0 text-n-slate-11" data-testid="inclamo-marketplaces-keep-key">{{ t('MARKETPLACES.FORM.KEEP_KEY') }}</p>
            <p v-if="place" :id="HINT_ID" class="mb-0 text-n-slate-11" data-testid="inclamo-marketplaces-key-place">{{ place }}</p>
            <p v-if="also" :id="ALSO_ID" class="mb-0 text-n-slate-11" data-testid="inclamo-marketplaces-key-also">{{ also }}</p>
          </template>
        </div>

        <div v-if="dayAsked" class="flex flex-col gap-1.5">
          <label :for="idOf(DAY)" class="!mb-0">
            {{ label(dayAsked) }}
            <span v-if="dayNote" class="font-normal text-n-slate-11">{{ dayNote }}</span>
          </label>
          <Input
            :id="idOf(DAY)"
            v-model="day"
            type="date"
            autocomplete="off"
            :aria-required="dayAsked.required"
            :aria-invalid="problem.field === DAY"
            :aria-describedby="describedBy(DAY, connected && DAY_HINT_ID)"
            data-testid="inclamo-marketplaces-field-credential_expires_on"
          />
          <p v-if="connected" :id="DAY_HINT_ID" class="mb-0 text-n-slate-11">{{ t('MARKETPLACES.FORM.DAY_OF_KEY') }}</p>
        </div>
      </div>

      <!-- Beside the button that caused it, in view however far the rest is scrolled. -->
      <p v-if="problem.text" :id="ERROR_ID" role="alert" class="mx-5 mb-0 shrink-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11" data-testid="inclamo-marketplaces-error">{{ problem.text }}</p>
      <footer class="flex shrink-0 flex-wrap items-center justify-end gap-2 px-5 py-3.5">
        <Button type="button" variant="ghost" data-testid="inclamo-marketplaces-cancel" @click="close">{{ t('DIALOG.CLOSE') }}</Button>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button type="submit" class="aria-disabled:opacity-50" :aria-disabled="saving" data-testid="inclamo-marketplaces-submit">{{ submitLabel }}</Button>
      </footer>
    </div>
  </Dialog>
</template>
