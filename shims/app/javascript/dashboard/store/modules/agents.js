// Stands in for Chatwoot's agents.js (kept as agents.chatwoot.js), the store of
// an account's agents, for two answers of the helpdesk that Chatwoot does not
// have (docs/behavior/account-invitation). The rest is Chatwoot's, as it is.
import * as types from '../mutation-types';
import AgentAPI from '../../api/agents';
import {
  state,
  getters,
  mutations,
  actions as chatwootActions,
} from './agents.chatwoot';

export const actions = {
  ...chatwootActions,

  // On a hosted installation a person is asked first: the answer holds no agent
  // but the words for the administrator. Nobody is added to the list, and the
  // words are thrown the way the dialog shows what it is told, with a mark for
  // AddAgent.vue, which closes it.
  create: async ({ commit }, agentInfo) => {
    let words = '';
    const commitAgent = (type, payload) => {
      if (type === types.default.ADD_AGENT && payload.invitation) {
        words = payload.message;
      } else {
        commit(type, payload);
      }
    };
    await chatwootActions.create({ commit: commitAgent }, agentInfo);
    if (words) {
      throw Object.assign(new Error(words), {
        invited: true,
        response: { data: { error: words } },
      });
    }
  },

  // Chatwoot's own drops what the helpdesk said of a refusal, such as of the
  // name of a person who works in several accounts. EditAgent.vue shows it
  // (patches/0007).
  update: async ({ commit }, { id, ...agentParams }) => {
    commit(types.default.SET_AGENT_UPDATING_STATUS, true);
    try {
      const response = await AgentAPI.update(id, agentParams);
      commit(types.default.EDIT_AGENT, response.data);
    } catch (error) {
      throw Object.assign(new Error(error), {
        refusal: error.response?.data?.error,
      });
    } finally {
      commit(types.default.SET_AGENT_UPDATING_STATUS, false);
    }
  },
};

export { state, getters, mutations };

export default { namespaced: true, state, getters, actions, mutations };
