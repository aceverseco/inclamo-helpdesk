<script setup>
// Stands in for Chatwoot's page of the articles (kept beside this file as
// PortalsArticlesIndexPage.chatwoot.vue) and renders it as it is, with who reads
// the articles of a closed help center above it
// (docs/behavior/website-account-agent-connection).
import ClosedHelpCenter from 'dashboard/inclamo/components/ClosedHelpCenter.vue';
import ChatwootArticles from './PortalsArticlesIndexPage.chatwoot.vue';
</script>

<template>
  <div class="flex flex-col w-full h-full bg-n-surface-1">
    <ClosedHelpCenter />
    <ChatwootArticles class="flex-1 min-h-0" />
  </div>
</template>
