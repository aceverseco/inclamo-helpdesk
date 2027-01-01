<script setup>
// Above the list of articles: who reads those of an account of a website while its
// help center is closed (capability website-account-agent-connection). Without it
// "Published" reads as shown to everybody. Nothing is said of an AI agent: whether
// one serves the account is not known here. The helpdesk is asked of the account
// only where the help center is closed: an account of any other kind can have one
// that is.
import { ref, computed, watch } from 'vue';
import { useRoute } from 'vue-router';
import { useMapGetter } from 'dashboard/composables/store.js';
import InclamoAPI from '../api';
import { t } from '../i18n';

const route = useRoute();
const portalBySlug = useMapGetter('portals/portalBySlug');
const closed = computed(() => portalBySlug.value(route.params.portalSlug)?.archived === true);
const ofWebsite = ref(false);

watch(
  closed,
  async isClosed => {
    if (!isClosed || ofWebsite.value) return;
    try {
      const { data } = await InclamoAPI.getStatus(route.params.accountId);
      ofWebsite.value = data.website_account === true;
    } catch {
      // Nothing is claimed of an account that is not known.
    }
  },
  { immediate: true }
);
</script>

<template>
  <div v-if="closed && ofWebsite" class="px-6 pt-4" data-testid="inclamo-help-center-closed">
    <p class="w-full max-w-5xl mx-auto p-2 rounded-md bg-n-alpha-black2 text-sm text-n-slate-11">{{ t('SETTINGS.AI_AGENT.WEBSITE.CLOSED_LIST') }}</p>
  </div>
</template>
