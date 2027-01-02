<script setup>
// What the chat says of itself on the page its link opens, where no site of the
// business is around it to say so: who answers, who handles the messages, what
// the browser keeps. The helpdesk gives the facts for the accounts whose chat is
// given by a link (Inclamo::WebsiteWidget::LinkNotice); here they become words,
// in the chat's language. In a frame, so on a site and in the editor's preview,
// there is no notice. In an app that opens the page there is: whose app it is, the
// business's own or one in which somebody tapped the link, the page cannot tell.
import { computed } from 'vue';
import { IFrameHelper } from 'widget/helpers/utils';
import { useWidgetWords } from './i18n';

const { t, locale } = useWidgetWords();
const notice = IFrameHelper.isIFrame()
  ? null
  : window.chatwootWebChannel.linkNotice;
// The one in the chat's language, as the words are: in English for the others.
const privacyUrl = computed(() => {
  const urls = notice?.privacy_urls ?? {};
  return urls[locale.value] ?? urls.en;
});
</script>

<!-- eslint-disable-next-line vue/no-root-v-if -->
<template>
  <p
    v-if="notice"
    role="note"
    dir="auto"
    class="inclamo-link-notice shrink-0 px-4 py-2 text-center text-n-slate-11"
  >
    {{ notice.ai ? t('INCLAMO_LINK_NOTICE.AI') : '' }}
    {{
      t(
        notice.cookie
          ? 'INCLAMO_LINK_NOTICE.MESSAGES_AND_COOKIE'
          : 'INCLAMO_LINK_NOTICE.MESSAGES',
        { name: notice.handled_by }
      )
    }}
    <a
      v-if="privacyUrl"
      :href="privacyUrl"
      target="_blank"
      rel="noopener noreferrer"
      class="underline underline-offset-2 text-n-slate-12"
      >{{ t('INCLAMO_LINK_NOTICE.PRIVACY') }}</a
    >
  </p>
</template>

<style>
.inclamo-link-notice {
  font-size: 13px;
  line-height: 18px;
}

/* The chat under the notice gets the height that is left, its composer too:
   it asks for the whole page, as in a frame. */
.inclamo-link-notice + * {
  min-height: 0;
}
</style>
