# Pixlo server

One Cloudflare Worker, no database:

- `GET /privacy` — the privacy policy page (the App Store listing and the app link here).
- `POST /delete-account` — revokes the person's Sign in with Apple token and deletes their RevenueCat
  customer, after checking the request really comes from them (a fresh Apple authorization code, or a
  Google id token, that must name the same user).

## Deploy

1. `npm install`, then `npx wrangler login` with your Cloudflare account (the free plan is enough).
2. Fill in `APPLE_KEY_ID` and `GOOGLE_CLIENT_ID` in `wrangler.toml`.
3. Set the two secrets (paste the values when asked; never commit them):
   - `npx wrangler secret put APPLE_PRIVATE_KEY` — the Sign in with Apple key: developer.apple.com →
     Keys → a key with Sign in with Apple enabled for `com.notcodesid.pixlo`; paste the .p8 file's text.
   - `npx wrangler secret put REVENUECAT_SECRET_KEY` — RevenueCat → Project settings → API keys → a
     secret key (`sk_…`).
4. `npx wrangler deploy`. It prints the address, such as `https://pixlo.<name>.workers.dev`.
5. Put that address in `Legal.serverURL` in the app (`iOS/CoachCamera/Account/Legal.swift`), and
   `<address>/privacy` in App Store Connect as the privacy policy URL.

## Test

`npm test` runs the Worker against stand-ins for Apple, Google and RevenueCat.
