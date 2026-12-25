import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './worker.mjs';

const GUILD = '111111111111111111';
const env = {THREAD_EXPORT_KEY: 'k'.repeat(43), DISCORD_BOT_TOKEN: 'bot', COMPANION_REVIEW_THREAD_ID: '222222222222222222'};
const link = (guild = GUILD, id = '333333333333333333') => 'https://discord.com/channels/' + guild + '/' + id;
const call = (url, {key = env.THREAD_EXPORT_KEY, settings = env} = {}) => worker.fetch(
  new Request('https://relay.test/v1/thread?url=' + encodeURIComponent(url), {headers: key ? {Authorization: 'Bearer ' + key} : {}}), settings, {});

function discord(t, {type = 11, guild = GUILD, total = 2, status = 200} = {}) {
  const calls = [];
  const all = Array.from({length: total}, (_, index) => ({id: String(total - index), timestamp: 't', author: {username: 'u'}, content: 'm' + (total - index)}));
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    const {pathname, searchParams} = new URL(url);
    calls.push([options.method || 'GET', pathname]);
    if (pathname.endsWith('/applications/@me')) return Response.json({flags: 1 << 19});
    if (pathname.endsWith('/channels/222222222222222222')) return Response.json({guild_id: GUILD});
    if (pathname.endsWith('/messages')) {
      if (status !== 200) return Response.json({}, {status});
      const before = Number(searchParams.get('before') || total + 1);
      return Response.json(all.filter(item => Number(item.id) < before).slice(0, 100));
    }
    return Response.json({guild_id: guild, type, name: 'thread'});
  });
  return calls;
}

test('rejects callers without the key and makes no Discord call', async t => {
  const calls = discord(t);
  assert.equal((await call(link(), {key: ''})).status, 401);
  assert.equal((await call(link(), {key: 'x'})).status, 401);
  assert.equal((await call(link(), {settings: {...env, THREAD_EXPORT_KEY: undefined}})).status, 404);
  assert.equal(calls.length, 0);
});

test('only reads threads in the StarPilot server', async t => {
  discord(t);
  assert.equal((await call('https://example.com/channels/1/2')).status, 400);
  assert.equal((await call(link('999999999999999999'))).status, 403);
});

test('refuses ordinary channels', async t => {
  discord(t, {type: 0});
  assert.equal((await call(link())).status, 403);
});

test('refuses threads from another server', async t => {
  discord(t, {guild: '999999999999999999'});
  assert.equal((await call(link())).status, 403);
});

test('returns every page oldest first using only GET', async t => {
  const calls = discord(t, {total: 150});
  const response = await call(link() + '/444444444444444444');
  const data = await response.json();
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('Cache-Control'), 'no-store');
  assert.equal(data.messages.length, 150);
  assert.equal(data.messages[0].content, 'm1');
  assert.equal(data.messages[149].content, 'm150');
  assert.equal(data.truncated, false);
  assert.equal(data.contentIntent, true);
  assert.equal(data.thread.linkedMessage, '444444444444444444');
  assert.ok(calls.every(([method]) => method === 'GET'));
});

test('stops at the page cap', async t => {
  discord(t, {total: 1100});
  const data = await (await call(link())).json();
  assert.equal(data.messages.length, 1000);
  assert.equal(data.truncated, true);
});

test('reports Discord refusals', async t => {
  discord(t, {status: 403});
  const refused = await call(link());
  assert.equal(refused.status, 502);
  assert.equal((await refused.json()).discordStatus, 403);
});
