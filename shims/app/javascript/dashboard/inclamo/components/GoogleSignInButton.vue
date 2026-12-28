<script setup>
// "Sign in with Google" on the login page, drawn as Chatwoot draws the button
// of its own way. An ordinary link: the way to Google begins on our server.
import { t } from '../i18n';
import { GOOGLE_SIGN_IN_PATH } from '../googleSignIn';
</script>

<template>
  <a
    :href="GOOGLE_SIGN_IN_PATH"
    data-testid="inclamo-google-sign-in"
    class="inline-flex justify-center w-full px-4 py-3 bg-n-background dark:bg-n-solid-3 items-center rounded-md shadow-sm ring-1 ring-inset ring-n-container dark:ring-n-container focus:outline-offset-0 hover:bg-n-alpha-2 dark:hover:bg-n-alpha-2"
  >
    <span class="i-logos-google-icon h-6" aria-hidden="true" />
    <span class="ml-2 text-base font-medium text-n-slate-12">{{ t('GOOGLE_SIGN_IN.BUTTON') }}</span>
  </a>
</template>
