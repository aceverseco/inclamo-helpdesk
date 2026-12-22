<script setup>
// The section of a conversation of comments in its sidebar: the post, its
// product, the thread's comments with what may be done with each and the
// private message. In a direct conversation that continues one, the way back.
defineProps({
  conversationId: { type: [Number, String], required: true },
  contactId: { type: [Number, String], default: undefined },
});
</script>

<template>
  <div data-testid="inclamo-comment-section" />
</template>
