<script setup>
// Stands in for Chatwoot's FinishSetup.vue (kept beside this file as
// FinishSetup.chatwoot.vue) and renders it as it is, except for a WhatsApp
// number whose webhook the setup has set already: Chatwoot's page tells the
// administrator to set it by hand all the same. Such a number gets the page
// without that part.
import { computed, ref, watch } from 'vue';
import { useRoute } from 'vue-router';
import { useStore } from 'vuex';
import QRCode from 'qrcode';
import WhatsappChannelAPI from 'dashboard/api/channel/whatsappChannel';
import EmptyState from 'dashboard/components/widgets/EmptyState.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import { isCloudNumber } from 'dashboard/inclamo/whatsapp/numbers';
import ChatwootFinishSetup from './FinishSetup.chatwoot.vue';

const route = useRoute();
const store = useStore();

const inbox = computed(() =>
  store.getters['inboxes/getInbox'](route.params.inbox_id)
);
const isSetUpHere = computed(
  () =>
    isCloudNumber(inbox.value) &&
    inbox.value.provider_config?.source === 'manual_setup_v2'
);
// null while Meta is asked.
const receives = ref(null);
const qrCode = ref('');

const ask = async () => {
  const { id, phone_number: phoneNumber } = inbox.value;
  try {
    const { data } = await WhatsappChannelAPI.getManualWebhookStatus(id);
    receives.value = Boolean(
      data.callback_configured && data.subscription_verified
    );
  } catch {
    receives.value = false;
  }
  if (!receives.value) return;

  qrCode.value = await QRCode.toDataURL(`https://wa.me/${phoneNumber}`);
};

// The inbox may be read after the page is opened.
watch(isSetUpHere, isOne => isOne && ask(), { immediate: true });
</script>

<template>
  <ChatwootFinishSetup v-if="!isSetUpHere || receives === false" />
  <div
    v-else-if="receives"
    class="h-full w-full overflow-auto p-6"
    data-testid="whatsapp-ready"
  >
    <EmptyState
      :title="$t('INBOX_MGMT.FINISH.TITLE')"
      :message="$t('INBOX_MGMT.FINISH.MESSAGE')"
    >
      <div v-if="qrCode" class="mt-8 flex flex-col items-center gap-3">
        <!-- Said right below it. -->
        <img
          :src="qrCode"
          alt=""
          class="size-48 rounded-lg shadow outline outline-1 outline-n-strong dark:invert"
        />
        <p class="mb-0 text-center text-sm text-n-slate-11">
          {{ $t('INBOX_MGMT.FINISH.WHATSAPP_QR_INSTRUCTION') }}
        </p>
      </div>
      <div class="mt-6 flex flex-wrap justify-center gap-2">
        <router-link
          :to="{ name: 'settings_inbox_show', params: { inboxId: inbox.id } }"
        >
          <Button
            outline
            slate
            :label="$t('INBOX_MGMT.FINISH.MORE_SETTINGS')"
          />
        </router-link>
        <router-link
          :to="{ name: 'inbox_dashboard', params: { inboxId: inbox.id } }"
        >
          <Button solid teal :label="$t('INBOX_MGMT.FINISH.BUTTON_TEXT')" />
        </router-link>
      </div>
    </EmptyState>
  </div>
  <div v-else class="flex h-full w-full items-center justify-center p-6">
    <Spinner class="text-n-slate-11" data-testid="whatsapp-checking" />
  </div>
</template>
