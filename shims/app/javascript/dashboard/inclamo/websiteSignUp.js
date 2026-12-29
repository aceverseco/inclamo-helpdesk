// The helpdesk's own sign-up page (docs/behavior/website-sign-up), which the
// server draws (Inclamo::WebsiteSignUpController). The login page links to it
// while the operator has it open; otherwise its address does not exist.
export const WEBSITE_SIGN_UP_PATH = '/inclamo/sign-up';

export const offersWebsiteSignUp = () => window.globalConfig?.INCLAMO_WEBSITE_SIGN_UP === true;
