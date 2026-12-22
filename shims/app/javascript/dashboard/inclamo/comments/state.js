// What the account may use of comments, asked once per account from the
// helpdesk: the menu entry, the sign-in window of a Page and the screens read it
// here. An installation without comments (window.globalConfig.INCLAMO_COMMENTS)
// is asked nothing.
import { computed, getCurrentInstance, reactive } from 'vue';
import { commentsApi } from './api';

const NOTHING = { platforms: [], permissions: [], accounts: [] };
const state = reactive({ accountId: null, ...NOTHING });

export const commentsOn = () => window.globalConfig?.INCLAMO_COMMENTS === true;

// Reads it for the account on screen. An answer for an account the member has
// left is dropped; without an answer the section stays hidden.
export async function loadComments(accountId) {
  const asked = Number(accountId);
  if (state.accountId !== asked) Object.assign(state, NOTHING, { accountId: asked });
  if (!commentsOn() || !asked) return;
  try {
    const { data } = await commentsApi.accounts();
    if (state.accountId !== asked) return;
    Object.assign(state, {
      platforms: data.platforms || [],
      permissions: data.permissions || [],
      accounts: data.accounts || [],
    });
  } catch {
    // A failed refresh keeps what the last answer showed.
  }
}

export const commentAccounts = computed(() => state.accounts);
export const commentPlatforms = computed(() => state.platforms);
// The section is there once the account has a Page or an Instagram account with comments.
export const commentsOffered = computed(() => state.accounts.length > 0);
// Meta's permissions to ask for beside those of direct messages.
export const commentPermissions = () => [...state.permissions];

const CHANNELS = ['facebook_comment', 'instagram_comment'];
export const isCommentConversation = conversation => CHANNELS.includes(conversation?.custom_attributes?.inclamo_channel);

// The conversation of comments a direct conversation continues (a private
// message was written into it), by its display id, or null.
export const commentConversationOf = conversation => {
  const id = Number(conversation?.additional_attributes?.inclamo_comment_conversation);
  return Number.isInteger(id) && id > 0 ? id : null;
};

// Whether the conversation the sidebar shows has the section: one of comments,
// or a direct one that continues it. Asked while the sidebar renders, so the
// conversations it reads are tracked.
export const hasCommentSection = conversationId => {
  if (!commentsOn()) return false;
  const conversation = getCurrentInstance()?.proxy?.$store?.getters?.getConversationById?.(conversationId);
  return isCommentConversation(conversation) || commentConversationOf(conversation) !== null;
};
