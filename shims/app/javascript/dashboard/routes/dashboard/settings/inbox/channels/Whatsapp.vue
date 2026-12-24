<script setup>
// Stands in for Chatwoot's Whatsapp.vue (kept beside this file as
// Whatsapp.chatwoot.vue) and renders it as it is, except for the choice of a
// provider where Embedded Signup is not offered: Chatwoot's page promises a
// connection through Meta without any setup, and then asks for all of it. The
// words here are Chatwoot's own for a setup by hand.
import { computed } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import ChannelSelector from 'dashboard/components/ChannelSelector.vue';
import { useMapGetter } from 'dashboard/composables/store';
import { offersEmbeddedSignup } from 'dashboard/inclamo/whatsapp/numbers';
import ChatwootWhatsapp from './Whatsapp.chatwoot.vue';

const route = useRoute();
const router = useRouter();
// Chatwoot then has the right words itself, and another way to go on.
const isRestricted = useMapGetter('globalConfig/isMetaInboxCreationDisabled');

const choosing = computed(
  () => !route.query.provider && !isRestricted.value && !offersEmbeddedSignup()
);

const choose = provider =>
  router.push({ name: route.name, params: route.params, query: { provider } });
</script>

<template>
  <div
    v-if="choosing"
    class="h-full w-full overflow-y-auto p-6"
    data-testid="whatsapp-provider-choice"
  >
    <h1 class="mb-2 text-lg font-medium text-n-slate-12">
      {{ $t('INBOX_MGMT.ADD.WHATSAPP.SELECT_PROVIDER.TITLE') }}
    </h1>
    <p class="mb-10 text-sm leading-relaxed text-n-slate-11">
      {{
        $t('INBOX_MGMT.ADD.WHATSAPP.SELECT_PROVIDER.RESTRICTION_DESCRIPTION')
      }}
    </p>
    <div class="flex flex-wrap justify-start gap-6">
      <ChannelSelector
        :title="$t('INBOX_MGMT.ADD.WHATSAPP.PROVIDERS.WHATSAPP_CLOUD')"
        :description="
          $t(
            'INBOX_MGMT.ADD.WHATSAPP.PROVIDERS.WHATSAPP_CLOUD_MANUAL_SETUP_DESC'
          )
        "
        icon="i-woot-whatsapp"
        data-testid="whatsapp-provider-cloud"
        @click="choose('whatsapp')"
      />
      <ChannelSelector
        :title="$t('INBOX_MGMT.ADD.WHATSAPP.PROVIDERS.TWILIO')"
        :description="$t('INBOX_MGMT.ADD.WHATSAPP.PROVIDERS.TWILIO_DESC')"
        icon="i-woot-twilio"
        data-testid="whatsapp-provider-twilio"
        @click="choose('twilio')"
      />
    </div>
  </div>
  <ChatwootWhatsapp v-else />
</template>
