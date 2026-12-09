// Pixlo's only server: a Cloudflare Worker with two jobs.
//   GET  /privacy         the privacy policy page, linked from the app and the App Store listing
//   POST /delete-account  deletes an account: revokes its Sign in with Apple token and deletes its
//                         RevenueCat customer, after checking the request comes from that account
// It stores nothing. Its secrets (set with `wrangler secret put`) are the Apple key and RevenueCat's
// secret key; its plain settings are in wrangler.toml.

import { policyPage } from './policy.js';

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === 'GET' && (url.pathname === '/privacy' || url.pathname === '/privacy/')) {
      return new Response(policyPage(env), { headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'public, max-age=3600' } });
    }
    if (request.method === 'GET' && url.pathname === '/') {
      return Response.redirect(new URL('/privacy', url).toString(), 302);
    }
    if (request.method === 'POST' && url.pathname === '/delete-account') {
      try {
        return json(200, await deleteAccount(await request.json(), env));
      } catch (error) {
        const status = error instanceof RequestError ? error.status : 500;
        if (status === 500) console.error(error);
        return json(status, { error: status === 500 ? 'Something went wrong.' : error.message });
      }
    }
    return json(404, { error: 'Not found.' });
  },
};

export class RequestError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

function json(status, body) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}

/**
 * The app sends { provider, userID, authorizationCode } for Apple, or { provider, userID, idToken }
 * for Google. The code or token proves the caller is that person: Apple's token exchange (or Google's
 * token check) must name the same user, or nothing is deleted.
 */
export async function deleteAccount(body, env, fetcher = fetch) {
  const { provider, userID } = body ?? {};
  if (typeof userID !== 'string' || !userID) throw new RequestError(400, 'Missing userID.');

  if (provider === 'apple') {
    if (typeof body.authorizationCode !== 'string') throw new RequestError(400, 'Missing authorizationCode.');
    await revokeApple(body.authorizationCode, userID, env, fetcher);
  } else if (provider === 'google') {
    if (typeof body.idToken !== 'string') throw new RequestError(400, 'Missing idToken.');
    await checkGoogle(body.idToken, userID, env, fetcher);
  } else {
    throw new RequestError(400, 'Unknown provider.');
  }

  // The app logs in to RevenueCat as "<provider>:<userID>".
  await deleteRevenueCatCustomer(`${provider}:${userID}`, env, fetcher);
  return { deleted: true };
}

// MARK: - Apple

async function revokeApple(code, userID, env, fetcher) {
  const clientSecret = await appleClientSecret(env);
  const form = (fields) => ({ method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(fields) });

  // Swap the fresh authorization code for a refresh token, and check whose it is.
  const tokenResponse = await fetcher('https://appleid.apple.com/auth/token', form({
    client_id: env.APPLE_CLIENT_ID, client_secret: clientSecret, code, grant_type: 'authorization_code',
  }));
  if (!tokenResponse.ok) throw new RequestError(401, 'Apple didn’t accept the authorization code.');
  const tokens = await tokenResponse.json();
  // The id token comes straight from Apple over TLS in answer to our own signed request, so reading
  // its claims without checking its signature is safe here.
  if (jwtClaims(tokens.id_token).sub !== userID) throw new RequestError(403, 'That code belongs to someone else.');

  const revokeResponse = await fetcher('https://appleid.apple.com/auth/revoke', form({
    client_id: env.APPLE_CLIENT_ID, client_secret: clientSecret,
    token: tokens.refresh_token ?? tokens.access_token,
    token_type_hint: tokens.refresh_token ? 'refresh_token' : 'access_token',
  }));
  if (!revokeResponse.ok) throw new Error(`Apple revoke failed: ${revokeResponse.status}`);
}

/** The client secret Apple asks for: a short-lived ES256 JWT signed with the Sign in with Apple key. */
export async function appleClientSecret(env, now = Math.floor(Date.now() / 1000)) {
  const header = { alg: 'ES256', kid: env.APPLE_KEY_ID };
  const claims = { iss: env.APPLE_TEAM_ID, iat: now, exp: now + 300, aud: 'https://appleid.apple.com', sub: env.APPLE_CLIENT_ID };
  const input = `${base64url(JSON.stringify(header))}.${base64url(JSON.stringify(claims))}`;
  const pem = env.APPLE_PRIVATE_KEY.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
  const key = await crypto.subtle.importKey('pkcs8', bytes(atob(pem)), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(input));
  return `${input}.${base64url(new Uint8Array(signature))}`;
}

// MARK: - Google

async function checkGoogle(idToken, userID, env, fetcher) {
  // Google's tokeninfo checks the signature and expiry for us.
  const response = await fetcher(`https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(idToken)}`);
  if (!response.ok) throw new RequestError(401, 'Google didn’t accept the sign-in token.');
  const info = await response.json();
  if (info.aud !== env.GOOGLE_CLIENT_ID) throw new RequestError(401, 'That token is for another app.');
  if (info.sub !== userID) throw new RequestError(403, 'That token belongs to someone else.');
}

// MARK: - RevenueCat

async function deleteRevenueCatCustomer(appUserID, env, fetcher) {
  const response = await fetcher(`https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(appUserID)}`, {
    method: 'DELETE', headers: { authorization: `Bearer ${env.REVENUECAT_SECRET_KEY}` },
  });
  // Someone who never bought anything may have no customer: that's already deleted.
  if (!response.ok && response.status !== 404) throw new Error(`RevenueCat delete failed: ${response.status}`);
}

// MARK: - Encoding

function bytes(binary) { return Uint8Array.from(binary, (c) => c.charCodeAt(0)); }

function base64url(data) {
  const binary = typeof data === 'string' ? unescape(encodeURIComponent(data)) : String.fromCharCode(...data);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function jwtClaims(jwt) {
  const part = String(jwt ?? '').split('.')[1];
  if (!part) throw new RequestError(401, 'Apple sent no id token.');
  return JSON.parse(decodeURIComponent(escape(atob(part.replace(/-/g, '+').replace(/_/g, '/')))));
}
