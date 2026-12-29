<script setup>
// Who writes in a conversation on a marketplace that does not say on whose side
// an author is (capability epicentr-order-comments): each with the side the
// helpdesk takes him for. An administrator can say that it is the other one, for
// the whole shop and for what comes in from then on; an agent only sees it.
import { ref } from 'vue';
import { Button } from '../ui/button';
import { marketplacesApi } from '../marketplaces';
import { t } from '../i18n';

const props = defineProps({
  connectionId: { type: Number, required: true },
  // [{ message_id, name, shop }]; `message_id` is a message he wrote.
  authors: { type: Array, required: true },
  administrator: { type: Boolean, default: false },
});
const emit = defineEmits(['changed']);

const TITLE_ID = 'inclamo-marketplace-authors-title';
const saving = ref(false);
const done = ref('');
const failed = ref(false);

const side = (name, shop) => t(shop ? 'MARKETPLACES.AUTHORS.SHOP' : 'MARKETPLACES.AUTHORS.OPERATOR', { name });

const mark = async ({ message_id: messageId, name, shop }) => {
  if (saving.value) return;
  saving.value = true;
  done.value = '';
  failed.value = false;
  try {
    await marketplacesApi.markAuthor(props.connectionId, messageId, !shop);
    done.value = shop ? '' : t('MARKETPLACES.AUTHORS.DONE', { name });
    emit('changed');
  } catch {
    failed.value = true;
  } finally {
    saving.value = false;
  }
};
</script>

<template>
  <section class="flex w-full flex-col gap-2 pt-1" :aria-labelledby="TITLE_ID" data-testid="inclamo-marketplace-authors">
    <h4 :id="TITLE_ID" class="m-0 text-xs font-medium text-n-slate-11">{{ t('MARKETPLACES.AUTHORS.TITLE') }}</h4>
    <ul class="reset-base m-0 flex list-none flex-col gap-2 p-0">
      <!-- By place: the message that stands for an author changes when he writes again. -->
      <li v-for="(author, index) in authors" :key="index" class="flex flex-col items-start gap-1" data-testid="inclamo-marketplace-author" :data-shop="author.shop">
        <span class="max-w-full break-words" data-testid="inclamo-marketplace-author-side">{{ side(author.name, author.shop) }}</span>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button
          v-if="administrator"
          type="button"
          size="sm"
          variant="outline"
          class="h-auto max-w-full whitespace-normal break-words border-solid py-1 text-start aria-disabled:opacity-50"
          :aria-disabled="saving"
          data-testid="inclamo-marketplace-author-mark"
          @click="mark(author)"
        >
          {{ side(author.name, !author.shop) }}
        </Button>
      </li>
    </ul>
    <!-- Always there, so that a screen reader hears what appears in it. -->
    <div role="status">
      <p v-if="done" class="mb-0 break-words text-xs text-n-teal-11" data-testid="inclamo-marketplace-authors-done">{{ done }}</p>
    </div>
    <p v-if="failed" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-marketplace-authors-failed">{{ t('MARKETPLACES.AUTHORS.NOT_SAVED') }}</p>
  </section>
</template>
