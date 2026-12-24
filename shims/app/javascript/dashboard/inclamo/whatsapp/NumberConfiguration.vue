<script setup>
// The Configuration tab of a WhatsApp number that works with the shop's own
// Meta app. The access token and the App secret are entered here and never
// shown: the server only says whether it has them.
import { computed, inject, nextTick, ref } from 'vue';
import InboxesAPI from 'dashboard/api/inboxes';
import InboxHealthAPI from 'dashboard/api/inboxHealth';
import { useAlert } from 'dashboard/composables';
import { useStore } from 'dashboard/composables/store';
import { Badge } from '../ui/badge';
import { Button } from '../ui/button';
import AppSecretField from './AppSecretField.vue';
import NumberNotice from './NumberNotice.vue';
import SecretField from './SecretField.vue';
import { lacksAppSecret, missingAccess, READ_HEALTH } from './numbers';
import { isAboutAppSecret, refusalText } from './refusals';
import { explainRefresh, templatesApi } from './templates';
import { t } from '../i18n';

const props = defineProps({
  inbox: { type: Object, required: true },
});

const store = useStore();
const readHealth = inject(READ_HEALTH, () => {});

const root = ref(null);
const token = ref('');
const secret = ref('');
const tokenField = ref(null);
const secretField = ref(null);
const errors = ref({});
const saving = ref(false);
// Why Meta was not told where to send the messages; null when nothing is wrong.
const receivingFailure = ref(null);
const retrying = ref(false);
const refreshing = ref(false);
const refreshFailure = ref('');

const config = computed(() => props.inbox.provider_config || {});
const missing = computed(() => missingAccess(props.inbox));

const refuse = async (field, text) => {
  errors.value = { [field]: text };
  await nextTick();
  (field === 'secret' ? secretField : tokenField).value?.focus();
};

// Which field a refused save is about, and the words for it.
const showRefusal = (error, entered) => {
  const enteredField = entered.api_key ? 'token' : 'secret';
  if (!error.response) return refuse(enteredField, t('WHATSAPP.ERRORS.no_answer'));

  const words = refusalText(error);
  if (words) return refuse(isAboutAppSecret(error) ? 'secret' : enteredField, words);
  // Chatwoot's check of the token, in words that name a field of its own. The
  // saved token is checked too, when only the App secret was entered.
  if (error.response.data?.attributes?.includes('provider_config')) return refuse('token', t(`WHATSAPP.ERRORS.${entered.api_key ? 'invalid_token' : 'saved_token_refused'}`));
  return refuse(enteredField, error.response.data?.message || t('WHATSAPP.ERRORS.other'));
};

// Meta sends messages through the app that issued the token, and only once that
// app was given our address. The access stays saved whatever comes of it.
const setUpReceiving = async () => {
  try {
    await InboxHealthAPI.registerWebhook(props.inbox.id);
    receivingFailure.value = null;
    return true;
  } catch (error) {
    receivingFailure.value = error.response ? String(error.response.data?.error || '') : t('WHATSAPP.ERRORS.no_answer');
    // The tab was left meanwhile.
    if (!root.value) useAlert(t('WHATSAPP.CONFIGURATION.RECEIVING_FAILED'));
    return false;
  } finally {
    readHealth();
  }
};

const retryReceiving = async () => {
  if (retrying.value) return;
  retrying.value = true;
  if (await setUpReceiving()) useAlert(t('WHATSAPP.CONFIGURATION.RECEIVING_SET'));
  retrying.value = false;
};

// Both at once, because after a move to another Meta app neither fits the other
// one's old value. A field left empty keeps what is saved.
const save = async () => {
  if (saving.value) return;
  const entered = Object.fromEntries(Object.entries({ api_key: token.value.trim(), app_secret: secret.value.trim() }).filter(([, value]) => value));
  if (!Object.keys(entered).length) {
    refuse(lacksAppSecret(props.inbox) ? 'secret' : 'token', t('WHATSAPP.CONFIGURATION.NOTHING_ENTERED'));
    return;
  }

  // What the server says about the secrets is not part of the configuration,
  // and a number with an access of its own is not one of Embedded Signup.
  const kept = Object.fromEntries(Object.entries(config.value).filter(([key]) => !key.endsWith('_saved')));
  if (kept.source === 'embedded_signup') delete kept.source;
  errors.value = {};
  saving.value = true;
  try {
    const { data } = await InboxesAPI.update(props.inbox.id, { channel: { provider_config: { ...kept, ...entered } } });
    token.value = '';
    secret.value = '';
    store.commit('inboxes/EDIT_INBOXES', data);
    if (await setUpReceiving()) useAlert(t('WHATSAPP.CONFIGURATION.SAVED'));
  } catch (error) {
    showRefusal(error, entered);
  } finally {
    saving.value = false;
  }
};

const refreshTemplates = async () => {
  if (refreshing.value) return;
  refreshing.value = true;
  refreshFailure.value = '';
  try {
    await templatesApi.refresh(props.inbox.id);
    useAlert(t('WHATSAPP.TEMPLATES.REFRESHED'));
  } catch (error) {
    refreshFailure.value = explainRefresh(error);
  } finally {
    refreshing.value = false;
  }
};
</script>

<template>
  <div ref="root" class="flex flex-col divide-y divide-n-weak text-sm text-n-slate-12" data-testid="whatsapp-configuration">
    <NumberNotice v-if="missing" role="status" class="mb-4" data-testid="whatsapp-no-app-secret">{{ t(missing) }}</NumberNotice>

    <section class="grid gap-4 py-5 lg:grid-cols-8 lg:gap-8" aria-labelledby="inclamo-whatsapp-access">
      <div class="lg:col-span-3">
        <h3 id="inclamo-whatsapp-access" class="m-0 text-heading-3">{{ t('WHATSAPP.CONFIGURATION.ACCESS') }}</h3>
        <p class="mb-0 mt-1 text-n-slate-11">{{ t('WHATSAPP.CONFIGURATION.ACCESS_HINT') }}</p>
      </div>
      <form class="flex min-w-0 flex-col items-stretch gap-5 lg:col-span-5" autocomplete="off" novalidate @submit.prevent="save">
        <SecretField
          ref="tokenField"
          v-model="token"
          :label="t('WHATSAPP.ACCESS_TOKEN')"
          :hint="t('WHATSAPP.ACCESS_TOKEN_HINT')"
          :error="errors.token"
          data-testid="whatsapp-token"
          @update:model-value="errors = {}"
        >
          <template #state>
            <Badge :variant="config.api_key_saved ? 'secondary' : 'outline'">{{ t(config.api_key_saved ? 'WHATSAPP.SAVED' : 'WHATSAPP.NOT_SET') }}</Badge>
          </template>
        </SecretField>
        <AppSecretField ref="secretField" v-model="secret" :error="errors.secret" @update:model-value="errors = {}">
          <template #state>
            <Badge :variant="config.app_secret_saved ? 'secondary' : 'outline'">{{ t(config.app_secret_saved ? 'WHATSAPP.SAVED' : 'WHATSAPP.NOT_SET') }}</Badge>
          </template>
        </AppSecretField>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button type="submit" class="self-start aria-disabled:opacity-50" :aria-disabled="saving" data-testid="whatsapp-save-access">
          {{ t(saving ? 'WHATSAPP.CONFIGURATION.SAVING' : 'WHATSAPP.CONFIGURATION.SAVE') }}
        </Button>
        <NumberNotice v-if="receivingFailure !== null" role="alert" data-testid="whatsapp-receiving-failure">
          {{ t('WHATSAPP.CONFIGURATION.RECEIVING_FAILED') }}
          <span v-if="receivingFailure" class="mt-1 block break-words text-n-slate-11">{{ receivingFailure }}</span>
          <template #action>
            <Button type="button" variant="outline" size="sm" class="aria-disabled:opacity-50" :aria-disabled="retrying" data-testid="whatsapp-receiving-retry" @click="retryReceiving">
              {{ t(retrying ? 'WHATSAPP.CONFIGURATION.RECEIVING_RETRYING' : 'WHATSAPP.CONFIGURATION.RECEIVING_RETRY') }}
            </Button>
          </template>
        </NumberNotice>
      </form>
    </section>

    <section class="grid gap-4 py-5 lg:grid-cols-8 lg:gap-8" aria-labelledby="inclamo-whatsapp-webhook">
      <div class="lg:col-span-3">
        <h3 id="inclamo-whatsapp-webhook" class="m-0 text-heading-3">{{ t('WHATSAPP.CONFIGURATION.WEBHOOK') }}</h3>
        <p class="mb-0 mt-1 text-n-slate-11">{{ t('WHATSAPP.CONFIGURATION.WEBHOOK_HINT') }}</p>
      </div>
      <dl class="m-0 flex min-w-0 flex-col gap-4 lg:col-span-5">
        <div v-if="inbox.callback_webhook_url" class="min-w-0" data-testid="whatsapp-callback-url">
          <dt class="mb-1.5 font-medium">{{ t('WHATSAPP.CONFIGURATION.CALLBACK_URL') }}</dt>
          <dd class="m-0"><woot-code :script="inbox.callback_webhook_url" lang="html" /></dd>
        </div>
        <div v-if="config.webhook_verify_token" class="min-w-0" data-testid="whatsapp-verify-token">
          <dt class="mb-1.5 font-medium">{{ t('WHATSAPP.CONFIGURATION.VERIFY_TOKEN') }}</dt>
          <dd class="m-0"><woot-code :script="config.webhook_verify_token" lang="html" /></dd>
        </div>
      </dl>
    </section>

    <section class="grid gap-4 py-5 lg:grid-cols-8 lg:gap-8" aria-labelledby="inclamo-whatsapp-templates">
      <div class="lg:col-span-3">
        <h3 id="inclamo-whatsapp-templates" class="m-0 text-heading-3">{{ t('WHATSAPP.TEMPLATES.HEADING') }}</h3>
        <p class="mb-0 mt-1 text-n-slate-11">{{ t('WHATSAPP.CONFIGURATION.TEMPLATES_HINT') }}</p>
        <RouterLink :to="{ name: 'settings_templates' }" class="mt-1 inline-block font-medium text-n-blue-11 underline">{{ t('WHATSAPP.CONFIGURATION.TEMPLATES_LINK') }}</RouterLink>
      </div>
      <div class="flex min-w-0 flex-col items-start gap-2 lg:col-span-5">
        <Button type="button" variant="outline" class="aria-disabled:opacity-50" :aria-disabled="refreshing" data-testid="whatsapp-refresh-templates" @click="refreshTemplates">
          {{ t(refreshing ? 'WHATSAPP.TEMPLATES.REFRESHING' : 'WHATSAPP.TEMPLATES.REFRESH') }}
        </Button>
        <p v-if="refreshFailure" role="alert" class="mb-0 text-n-ruby-11" data-testid="whatsapp-refresh-failure">{{ refreshFailure }}</p>
      </div>
    </section>
  </div>
</template>
