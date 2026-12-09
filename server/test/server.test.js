import { test } from 'node:test';
import assert from 'node:assert/strict';
import worker, { deleteAccount, appleClientSecret, RequestError } from '../src/index.js';

// A real P-256 key, made for the test, standing in for the Sign in with Apple key.
const { privateKey, publicKey } = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', privateKey)).toString('base64');
const env = {
  APPLE_TEAM_ID: 'TEAM', APPLE_CLIENT_ID: 'com.notcodesid.pixlo', APPLE_KEY_ID: 'KEY',
  APPLE_PRIVATE_KEY: `-----BEGIN PRIVATE KEY-----\n${pkcs8.match(/.{1,64}/g).join('\n')}\n-----END PRIVATE KEY-----`,
  REVENUECAT_SECRET_KEY: 'sk_test', GOOGLE_CLIENT_ID: 'google-client', CONTACT_EMAIL: 'notcodesid@gmail.com',
};

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const idToken = (sub) => `${b64({ alg: 'RS256' })}.${b64({ sub })}.sig`;

// Records each request and answers like Apple, Google and RevenueCat would.
function fakeServices({ appleSub = 'apple-user', googleSub = 'google-user', googleAud = 'google-client', revenueCat = 200 } = {}) {
  const calls = [];
  const fetcher = async (url, init = {}) => {
    calls.push({ url: String(url), init });
    const u = new URL(url);
    if (u.pathname === '/auth/token') return Response.json({ refresh_token: 'refresh', id_token: idToken(appleSub) });
    if (u.pathname === '/auth/revoke') return new Response('', { status: 200 });
    if (u.host === 'oauth2.googleapis.com') return Response.json({ sub: googleSub, aud: googleAud });
    if (u.host === 'api.revenuecat.com') return new Response('', { status: revenueCat });
    throw new Error('unexpected ' + url);
  };
  return { calls, fetcher };
}

test('Apple: revokes the token and deletes the RevenueCat customer', async () => {
  const { calls, fetcher } = fakeServices();
  const result = await deleteAccount({ provider: 'apple', userID: 'apple-user', authorizationCode: 'code' }, env, fetcher);
  assert.deepEqual(result, { deleted: true });
  assert.deepEqual(calls.map((c) => new URL(c.url).pathname), ['/auth/token', '/auth/revoke', '/v1/subscribers/apple%3Aapple-user']);
  const revoke = calls[1].init.body;
  assert.equal(revoke.get('token'), 'refresh');
  assert.equal(revoke.get('token_type_hint'), 'refresh_token');
  assert.equal(calls[2].init.method, 'DELETE');
  assert.equal(calls[2].init.headers.authorization, 'Bearer sk_test');
});

test('Apple: a code for someone else deletes nothing', async () => {
  const { calls, fetcher } = fakeServices({ appleSub: 'someone-else' });
  await assert.rejects(deleteAccount({ provider: 'apple', userID: 'apple-user', authorizationCode: 'code' }, env, fetcher),
    (e) => e instanceof RequestError && e.status === 403);
  assert.equal(calls.length, 1);
});

test('Google: checks the token, then deletes the RevenueCat customer', async () => {
  const { calls, fetcher } = fakeServices();
  await deleteAccount({ provider: 'google', userID: 'google-user', idToken: 'tok' }, env, fetcher);
  assert.equal(calls[1].url, 'https://api.revenuecat.com/v1/subscribers/google%3Agoogle-user');
});

test('Google: a token for another app or person deletes nothing', async () => {
  for (const options of [{ googleAud: 'other-app' }, { googleSub: 'someone-else' }]) {
    const { calls, fetcher } = fakeServices(options);
    await assert.rejects(deleteAccount({ provider: 'google', userID: 'google-user', idToken: 'tok' }, env, fetcher), RequestError);
    assert.equal(calls.length, 1);
  }
});

test('A customer RevenueCat never saw counts as deleted', async () => {
  const { fetcher } = fakeServices({ revenueCat: 404 });
  assert.deepEqual(await deleteAccount({ provider: 'google', userID: 'google-user', idToken: 'tok' }, env, fetcher), { deleted: true });
});

test('Bad requests are refused', async () => {
  for (const body of [{}, { provider: 'apple', userID: 'x' }, { provider: 'other', userID: 'x' }]) {
    await assert.rejects(deleteAccount(body, env, fakeServices().fetcher), (e) => e.status === 400);
  }
});

test('The Apple client secret is an ES256 JWT that verifies with the key', async () => {
  const jwt = await appleClientSecret(env, 1000);
  const [h, c, s] = jwt.split('.');
  assert.deepEqual(JSON.parse(Buffer.from(h, 'base64url')), { alg: 'ES256', kid: 'KEY' });
  assert.deepEqual(JSON.parse(Buffer.from(c, 'base64url')),
    { iss: 'TEAM', iat: 1000, exp: 1300, aud: 'https://appleid.apple.com', sub: 'com.notcodesid.pixlo' });
  const ok = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, publicKey, Buffer.from(s, 'base64url'), new TextEncoder().encode(`${h}.${c}`));
  assert.ok(ok);
});

test('Serves the policy page', async () => {
  const response = await worker.fetch(new Request('https://pixlo.example/privacy'), env);
  assert.equal(response.status, 200);
  const html = await response.text();
  assert.match(html, /Privacy Policy/);
  assert.match(html, /mailto:notcodesid@gmail.com/);
});

test('The delete route answers with JSON errors', async () => {
  const response = await worker.fetch(new Request('https://pixlo.example/delete-account', { method: 'POST', body: '{}' }), env);
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: 'Missing userID.' });
});
