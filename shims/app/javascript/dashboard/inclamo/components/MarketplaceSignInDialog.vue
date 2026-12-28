<script setup>
// Stands before a marketplace that lets the helpdesk in by its own sign-in: says
// what the marketplace will ask for and what of it is used here, and asks for
// the country where there is a choice. The sign-in opens in this tab, since its
// return is accepted only in the browser that started it.
import { computed, nextTick, onBeforeUnmount, onDeactivated, onMounted, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { Button } from '../ui/button';
import { explain, fieldLabel, keyAction, marketplacesApi, rememberSignIn } from '../marketplaces';
import { t } from '../i18n';

// refused: the helpdesk gave no address to sign in at.
const emit = defineEmits(['refused']);

const TITLE_ID = 'inclamo-marketplaces-sign-in-title';
const BEFORE_ID = 'inclamo-marketplaces-sign-in-before';
const COUNTRY_ID = 'inclamo-marketplaces-country';

const dialog = ref(null);
const frame = ref(null);
const platform = ref(null);
// The shop of the list that signs in again; null: a new one.
const shop = ref(null);
const country = ref('');
const leaving = ref(false);
const problem = ref('');
// One opening of the dialog: whoever has closed it is not sent away any more.
let opening = null;

const title = computed(() =>
  shop.value
    ? t('MARKETPLACES.FORM.KEY_OF', { action: keyAction(shop.value, platform.value), shop: shop.value.name })
    : t(`MARKETPLACES.PLATFORMS.${platform.value.key}.CONNECT`)
);
// A shop stays on the site of its country.
const choice = computed(() => !shop.value && platform.value.countries.length > 1);

const forget = () => {
  opening = null;
  leaving.value = false;
  problem.value = '';
};
const open = async (about, connection = null) => {
  forget();
  opening = {};
  platform.value = about;
  shop.value = connection;
  country.value = connection?.country || about.countries[0]?.code;
  dialog.value.open();
  await nextTick();
  // Chatwoot's dialog has no name of its own for a screen reader.
  const element = frame.value?.closest('dialog');
  element?.setAttribute('aria-labelledby', TITLE_ID);
  element?.setAttribute('aria-describedby', BEFORE_ID);
  frame.value?.querySelector('select, [type="submit"]')?.focus();
};
// Nothing to close once the page is gone.
const close = () => dialog.value?.close();
// The settings frame keeps a page it has left, and would leave the dialog open.
onDeactivated(() => opening && close());

// The browser's Back may show this page as it was left, still on its way out.
const cameBack = ({ persisted }) => persisted && opening && close();
onMounted(() => window.addEventListener('pageshow', cameBack));
onBeforeUnmount(() => window.removeEventListener('pageshow', cameBack));

const signIn = async () => {
  if (leaving.value) return;
  const asked = opening;
  const { key, title: name } = platform.value;
  const again = shop.value && { connection_id: shop.value.id };
  problem.value = '';
  leaving.value = true;
  try {
    const { data } = await marketplacesApi.authorize({ platform: key, country: country.value, ...again });
    if (asked !== opening) return;
    rememberSignIn({ title: name, ...again });
    // The button stays busy until the marketplace's page is there.
    window.open(data.authorize_url, '_self');
  } catch (failure) {
    if (asked === opening) {
      problem.value = explain(failure, platform.value);
      leaving.value = false;
    }
    emit('refused');
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog ref="dialog" :show-cancel-button="false" :show-confirm-button="false" @confirm="signIn" @close="forget">
    <!-- Edge to edge inside Chatwoot's dialog: the buttons stay in view while the rest scrolls. -->
    <div ref="frame" class="-m-6 flex max-h-[calc(100dvh-3rem)] flex-col text-sm text-n-slate-12" data-testid="inclamo-marketplaces-sign-in">
      <header class="flex shrink-0 items-center justify-between gap-3 border-b border-n-weak px-5 py-3.5">
        <h3 :id="TITLE_ID" class="m-0 min-w-0 break-words text-base font-semibold">{{ title }}</h3>
        <Button type="button" variant="ghost" size="icon-sm" :title="t('DIALOG.CLOSE')" :aria-label="t('DIALOG.CLOSE')" data-testid="inclamo-marketplaces-sign-in-close" @click="close">
          <span class="i-lucide-x size-4" aria-hidden="true" />
        </Button>
      </header>

      <div class="flex min-h-0 flex-1 flex-col gap-5 overflow-y-auto p-5">
        <p :id="BEFORE_ID" class="mb-0 leading-5" data-testid="inclamo-marketplaces-sign-in-before">{{ t(`MARKETPLACES.PLATFORMS.${platform.key}.BEFORE_SIGN_IN`) }}</p>
        <div v-if="choice" class="flex flex-col gap-1.5">
          <label :for="COUNTRY_ID" class="!mb-0">{{ fieldLabel(platform, 'country') }}</label>
          <select :id="COUNTRY_ID" v-model="country" class="!mb-0" data-testid="inclamo-marketplaces-country" @change="problem = ''">
            <option v-for="one in platform.countries" :key="one.code" :value="one.code">{{ one.title }}</option>
          </select>
        </div>
      </div>

      <p v-if="problem" role="alert" class="mx-5 mb-0 shrink-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11" data-testid="inclamo-marketplaces-sign-in-error">{{ problem }}</p>
      <footer class="flex shrink-0 flex-wrap items-center justify-end gap-2 px-5 py-3.5">
        <Button type="button" variant="ghost" data-testid="inclamo-marketplaces-sign-in-cancel" @click="close">{{ t('DIALOG.CLOSE') }}</Button>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button type="submit" class="aria-disabled:opacity-50" :aria-disabled="leaving" data-testid="inclamo-marketplaces-sign-in-go">
          {{ t(leaving ? 'MARKETPLACES.SIGN_IN.GOING' : 'MARKETPLACES.SIGN_IN.GO', { platform: platform.title }) }}
        </Button>
      </footer>
    </div>
  </Dialog>
</template>
