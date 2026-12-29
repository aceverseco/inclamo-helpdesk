<script setup>
// Stands in for Chatwoot's page of the agents (kept beside this file as
// Index.chatwoot.vue) and renders it as it is, with the people who were invited
// and have not answered below it (docs/behavior/account-invitation).
import WaitingInvitations from 'dashboard/inclamo/components/WaitingInvitations.vue';
import ChatwootAgents from './Index.chatwoot.vue';
</script>

<template>
  <div class="flex flex-col w-full gap-8">
    <ChatwootAgents />
    <WaitingInvitations />
  </div>
</template>
