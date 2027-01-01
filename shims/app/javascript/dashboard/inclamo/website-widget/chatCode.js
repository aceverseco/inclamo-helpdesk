// The code that puts a website inbox's chat on a person's own site. Setup and
// the widget's settings page give the same (ChatCode.vue). It names this
// helpdesk and the inbox's token, and not the address of the site.

// The chat on a page of its own, for a place that takes a link and no code, such
// as a profile. The helpdesk finds the visitor again there
// (Custom::WidgetsController).
export const chatLink = websiteToken =>
  `${window.location.origin}/widget?website_token=${encodeURIComponent(websiteToken)}`;

// A value as a string of the code. The code is read as HTML before it is run,
// so a "<" of the value must not close or open a tag there.
const text = value => JSON.stringify(String(value)).replace(/</g, '\\u003c');

export const chatCode = websiteToken =>
  `<script>\n(function(d,t){\n  var base=${text(window.location.origin)};\n  var s=d.createElement(t);s.src=base+'/packs/js/sdk.js';s.async=true;\n  s.onload=function(){window.chatwootSDK.run({baseUrl:base,websiteToken:${text(websiteToken)}})};\n  d.head.appendChild(s);\n})(document,'script');\n<${'/'}script>`;
