// The privacy policy page. Its wording matches the policy inside the app (AccountSheet.swift's
// PrivacyPolicyScreen): change both together.

import { caveatWoff2 } from './font.js';

export const POLICY_DATE = '9 December 2026';

export function sections(contactEmail) {
  return [
    ['What Pixlo collects', 'Almost nothing. When you sign in with Apple or Google we get an ID for your account, and your name and email if you choose to share them. We keep these on your phone.'],
    ['Your photos', 'Your photos never leave your phone. The composition guide runs on the phone itself, and Pixlo has no server that receives images.'],
    ['Purchases', 'Payments are handled by Apple. We use RevenueCat to know whether you have Pro. RevenueCat receives your account ID and your plan, and nothing else.'],
    ['Ads and tracking', 'Pixlo shows no ads and uses no tracking or analytics that follow you across apps or websites.'],
    ['Deleting your data', 'Delete your account in Account → Delete account. We revoke Pixlo’s access to your Apple sign-in, ask RevenueCat to delete your record, and forget your account on your phone. Photos saved to your Photos app stay there.'],
    ['Children', 'Pixlo is not made for children under 13 and we do not knowingly collect their data.'],
    ['Changes', 'If this policy changes, we will update the date above and tell you in the app.'],
    ['Contact', `Questions? Write to <a href="mailto:${contactEmail}">${contactEmail}</a>.`],
  ];
}

export function policyPage(env) {
  const body = sections(env.CONTACT_EMAIL).map(([title, text]) => `<h2>${title}</h2>\n<p>${text}</p>`).join('\n');
  return `<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Pixlo · Privacy Policy</title>
<style>
@font-face { font-family: Caveat; font-weight: 700; src: url(data:font/woff2;base64,${caveatWoff2}) format('woff2'); }
:root { color-scheme: light; }
body { margin: 0; background: #fff; color: #111827; font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", Inter, system-ui, sans-serif; }
main { max-width: 640px; margin: 0 auto; padding: 40px 24px 64px; }
.hand { font-family: Caveat, cursive; font-weight: 700; font-size: 24px; color: #0031E2; transform: rotate(-2deg); transform-origin: 0 50%; display: inline-block; }
h1 { font-size: 34px; font-weight: 800; letter-spacing: -0.02em; margin: 4px 0 0; }
.date { color: #6B7280; font-size: 14px; margin-top: 4px; }
h2 { font-size: 18px; font-weight: 800; margin: 28px 0 0; }
p { color: #374151; margin: 6px 0 0; }
a { color: #0031E2; }
</style>
</head><body><main>
<span class="hand">the boring-but-important bit</span>
<h1>Privacy Policy</h1>
<div class="date">Last updated ${POLICY_DATE}</div>
${body}
</main></body></html>`;
}
