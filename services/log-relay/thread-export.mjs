const API = 'https://discord.com/api/v10';
const LINK = /^https:\/\/(?:(?:ptb|canary)\.)?discord(?:app)?\.com\/channels\/(\d{15,22})\/(\d{15,22})(?:\/(\d{15,22}))?\/?$/;
const THREADS = [10, 11, 12];
const PAGES = 10;
const reply = (data, status = 200) => Response.json(data, {status, headers: {'Cache-Control': 'no-store'}});

async function digest(value) {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value)));
}

async function allowed(header, key) {
  const [a, b] = await Promise.all([digest(header), digest('Bearer ' + key)]);
  return a.reduce((diff, byte, index) => diff | byte ^ b[index], 0) === 0;
}

function componentText(components = []) {
  return components.flatMap(item => [
    ...(typeof item.content === 'string' ? [item.content] : []),
    ...componentText(item.components),
    ...(item.accessory ? componentText([item.accessory]) : [])
  ]);
}

function body(message) {
  const embeds = (message.embeds || []).map(embed => [
    embed.title, embed.description, ...(embed.fields || []).map(field => field.name + ': ' + field.value), embed.image?.url
  ].filter(Boolean).join('\n'));
  return {
    content: message.content || '',
    cards: [...embeds, ...componentText(message.components)].filter(Boolean),
    files: (message.attachments || []).map(({filename, url, content_type, size}) => ({filename, url, type: content_type, size}))
  };
}

function entry(message) {
  const forwarded = (message.message_snapshots || []).map(item => body(item.message));
  return {
    id: message.id,
    at: message.timestamp,
    edited: message.edited_timestamp || undefined,
    author: message.author?.global_name || message.author?.username,
    bot: message.author?.bot || undefined,
    replyTo: message.message_reference?.message_id,
    ...body(message),
    forwarded: forwarded.length ? forwarded : undefined
  };
}

export async function threadExport(request, env) {
  if (!env.THREAD_EXPORT_KEY || !env.DISCORD_BOT_TOKEN || !env.COMPANION_REVIEW_THREAD_ID) return reply({error: 'Not found'}, 404);
  if (!await allowed(request.headers.get('Authorization') || '', env.THREAD_EXPORT_KEY)) return reply({error: 'Unauthorized'}, 401);
  const match = LINK.exec(new URL(request.url).searchParams.get('url') || '');
  if (!match) return reply({error: 'Pass a Discord thread or message link as url.'}, 400);
  const [, guild, id, linked] = match;
  const read = path => fetch(API + path, {headers: {Authorization: 'Bot ' + env.DISCORD_BOT_TOKEN}, redirect: 'manual', signal: AbortSignal.timeout(15000)});
  const failed = response => reply({error: 'Discord refused the read.', discordStatus: response.status,
    retryAfter: response.headers.get('Retry-After') || undefined}, response.status === 429 ? 429 : 502);

  const home = await read('/channels/' + env.COMPANION_REVIEW_THREAD_ID);
  if (!home.ok) return failed(home);
  if ((await home.json()).guild_id !== guild) return reply({error: 'That link is outside the StarPilot server.'}, 403);
  const found = await read('/channels/' + id);
  if (!found.ok) return failed(found);
  const thread = await found.json();
  if (thread.guild_id !== guild || !THREADS.includes(thread.type)) return reply({error: 'That link is not a StarPilot thread.'}, 403);

  const messages = [];
  let before = '', more = true;
  for (let page = 0; more && page < PAGES; page++) {
    const response = await read('/channels/' + id + '/messages?limit=100' + (before && '&before=' + before));
    if (!response.ok) return failed(response);
    const batch = await response.json();
    messages.push(...batch);
    more = batch.length === 100;
    before = batch.at(-1)?.id || '';
  }

  const app = await read('/applications/@me');
  const flags = app.ok ? (await app.json()).flags : undefined;
  return reply({
    thread: {id, name: thread.name, linkedMessage: linked},
    contentIntent: flags === undefined ? null : Boolean(flags & (1 << 18 | 1 << 19)),
    truncated: more,
    messages: messages.reverse().map(entry)
  });
}
