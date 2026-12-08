// Incar Telegram bridge (Cloudflare Worker + D1).
//
// Tablet (no Telegram installed)          Worker                       Telegram
//  POST /api/pair        ───────────────▶ new code + device token
//  shows QR t.me/<bot>?start=<code>
//                         phone scans QR, taps Start ──▶ /start <code> ──▶ POST /webhook
//                                                         code → chat_id saved
//  GET  /api/status      ───────────────▶ { linked: true, name }
//  POST /api/report      ───────────────▶ sendMessage(chat_id, text) ───▶ user
//  POST /api/unlink      ───────────────▶ device removed
//
// The bot token never leaves the Worker; the tablet keeps only its device token
// (the DB stores its SHA-256, so a DB dump can't be used to send reports).

const PAIR_TTL_SEC = 10 * 60;
const REPORT_MIN_INTERVAL_SEC = 20;
const UNLINKED_DEVICE_TTL_SEC = 24 * 60 * 60;
const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O/1/I
const TG_LIMIT = 4096;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    try {
      if (request.method === 'POST' && url.pathname === '/webhook') return await webhook(request, env);
      if (request.method === 'POST' && url.pathname === '/api/pair') return await pair(request, env);
      if (request.method === 'GET' && url.pathname === '/api/status') return await status(request, env);
      if (request.method === 'POST' && url.pathname === '/api/report') return await report(request, env);
      if (request.method === 'POST' && url.pathname === '/api/unlink') return await unlink(request, env);
      if (request.method === 'GET' && url.pathname === '/setup') return await setup(request, env, url);
      return json({ error: 'not_found' }, 404);
    } catch (e) {
      console.error(e);
      return json({ error: 'internal' }, 500);
    }
  },
};

// ------------------------------------------------------------------ tablet API

async function pair(request, env) {
  const now = nowSec();
  await env.DB.batch([
    env.DB.prepare('DELETE FROM pairs WHERE expires_at < ?').bind(now),
    env.DB.prepare('DELETE FROM devices WHERE chat_id IS NULL AND created_at < ?').bind(now - UNLINKED_DEVICE_TTL_SEC),
  ]);

  // An already-registered tablet keeps its token (re-pairing to another chat).
  let token = bearer(request);
  let hash = token ? await sha256(token) : null;
  const known = hash ? await env.DB.prepare('SELECT 1 FROM devices WHERE token = ?').bind(hash).first() : null;
  if (!known) {
    token = randomHex(32);
    hash = await sha256(token);
    await env.DB.prepare('INSERT INTO devices (token, created_at) VALUES (?, ?)').bind(hash, now).run();
  }

  const code = randomCode(8);
  await env.DB.prepare('INSERT INTO pairs (code, token, expires_at) VALUES (?, ?, ?)')
    .bind(code, hash, now + PAIR_TTL_SEC)
    .run();

  return json({
    token,
    code,
    link: `https://t.me/${env.BOT_USERNAME}?start=${code}`,
    expiresIn: PAIR_TTL_SEC,
  });
}

async function status(request, env) {
  const device = await deviceFor(request, env);
  if (!device) return json({ error: 'unknown_device' }, 401);
  return json({ linked: device.chat_id != null, name: device.chat_name ?? null });
}

async function report(request, env) {
  const device = await deviceFor(request, env);
  if (!device) return json({ error: 'unknown_device' }, 401);
  if (device.chat_id == null) return json({ error: 'not_linked' }, 409);

  const now = nowSec();
  if (device.last_report && now - device.last_report < REPORT_MIN_INTERVAL_SEC) {
    return json({ error: 'too_often', retryIn: REPORT_MIN_INTERVAL_SEC - (now - device.last_report) }, 429);
  }

  const body = await request.json().catch(() => ({}));
  const text = typeof body.text === 'string' ? body.text.trim() : '';
  if (!text) return json({ error: 'empty' }, 400);

  const res = await sendText(env, device.chat_id, text);
  if (!res.ok) {
    // 403: the user blocked the bot -> the link is dead, tablet must pair again.
    if (res.error_code === 403) {
      await env.DB.prepare('UPDATE devices SET chat_id = NULL, chat_name = NULL WHERE token = ?').bind(device.token).run();
      return json({ error: 'blocked' }, 409);
    }
    return json({ error: 'telegram', detail: res.description ?? null }, 502);
  }
  await env.DB.prepare('UPDATE devices SET last_report = ? WHERE token = ?').bind(now, device.token).run();
  return json({ ok: true });
}

async function unlink(request, env) {
  const device = await deviceFor(request, env);
  if (!device) return json({ ok: true });
  await env.DB.batch([
    env.DB.prepare('DELETE FROM devices WHERE token = ?').bind(device.token),
    env.DB.prepare('DELETE FROM pairs WHERE token = ?').bind(device.token),
  ]);
  if (device.chat_id != null) await tg(env, 'sendMessage', { chat_id: device.chat_id, text: 'Планшет Incar отключён.' });
  return json({ ok: true });
}

// ------------------------------------------------------------------ Telegram webhook

async function webhook(request, env) {
  if (request.headers.get('X-Telegram-Bot-Api-Secret-Token') !== env.WEBHOOK_SECRET) {
    return new Response('forbidden', { status: 403 });
  }
  const update = await request.json().catch(() => null);
  const msg = update?.message;
  if (!msg?.text || msg.chat?.type !== 'private') return new Response('ok');

  const chatId = msg.chat.id;
  const [cmd, arg] = msg.text.trim().split(/\s+/, 2);

  if (cmd === '/start' && arg) {
    await confirmPair(env, chatId, displayName(msg.from), arg.toUpperCase());
  } else if (cmd === '/stop') {
    const { meta } = await env.DB.prepare('DELETE FROM devices WHERE chat_id = ?').bind(chatId).run();
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: meta.changes ? `Отключено планшетов: ${meta.changes}.` : 'Подключённых планшетов нет.',
    });
  } else if (cmd === '/status') {
    const row = await env.DB.prepare('SELECT COUNT(*) AS n FROM devices WHERE chat_id = ?').bind(chatId).first();
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: row.n ? `Подключено планшетов: ${row.n}. Отключить: /stop` : 'Подключённых планшетов нет.',
    });
  } else {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text:
        'Это бот Incar: присылает отчёты диагностики автомобиля.\n\n' +
        'Чтобы подключить планшет: Incar → «Состояние» → «В Telegram», отсканируйте QR-код камерой телефона ' +
        'и нажмите «Старт».\n\n/status — подключённые планшеты\n/stop — отключить все',
    });
  }
  return new Response('ok');
}

async function confirmPair(env, chatId, name, code) {
  const now = nowSec();
  const row = await env.DB.prepare('SELECT token FROM pairs WHERE code = ? AND expires_at >= ?').bind(code, now).first();
  if (!row) {
    await tg(env, 'sendMessage', {
      chat_id: chatId,
      text: 'Код устарел или неверный. Откройте QR-код на планшете заново и отсканируйте ещё раз.',
    });
    return;
  }
  await env.DB.batch([
    env.DB.prepare('UPDATE devices SET chat_id = ?, chat_name = ?, linked_at = ? WHERE token = ?').bind(chatId, name, now, row.token),
    env.DB.prepare('DELETE FROM pairs WHERE token = ?').bind(row.token),
  ]);
  await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: '✅ Планшет Incar подключён. Отчёты диагностики будут приходить сюда.\n\nОтключить: /stop',
  });
}

// ------------------------------------------------------------------ one-time webhook setup

// Open https://<worker>/setup?secret=<WEBHOOK_SECRET> once after deploy.
async function setup(request, env, url) {
  if (url.searchParams.get('secret') !== env.WEBHOOK_SECRET) return json({ error: 'forbidden' }, 403);
  const res = await tg(env, 'setWebhook', {
    url: `${url.origin}/webhook`,
    secret_token: env.WEBHOOK_SECRET,
    allowed_updates: ['message'],
    drop_pending_updates: true,
  });
  await tg(env, 'setMyCommands', {
    commands: [
      { command: 'status', description: 'Подключённые планшеты' },
      { command: 'stop', description: 'Отключить все планшеты' },
    ],
  });
  return json(res);
}

// ------------------------------------------------------------------ helpers

async function sendText(env, chatId, text) {
  const chunk = text.length > TG_LIMIT ? text.slice(0, TG_LIMIT - 1) + '…' : text;
  const res = await tg(env, 'sendMessage', {
    chat_id: chatId,
    text: chunk,
    parse_mode: 'HTML',
    disable_web_page_preview: true,
  });
  // Broken markup (e.g. cut in the middle of a tag) -> resend as plain text.
  if (!res.ok && res.error_code === 400 && /parse entities/i.test(res.description ?? '')) {
    return tg(env, 'sendMessage', { chat_id: chatId, text: chunk.replace(/<[^>]+>/g, '') });
  }
  return res;
}

async function tg(env, method, payload) {
  const r = await fetch(`https://api.telegram.org/bot${env.BOT_TOKEN}/${method}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(payload),
  });
  return r.json();
}

async function deviceFor(request, env) {
  const token = bearer(request);
  if (!token) return null;
  return env.DB.prepare('SELECT * FROM devices WHERE token = ?').bind(await sha256(token)).first();
}

function bearer(request) {
  const h = request.headers.get('Authorization') ?? '';
  const m = /^Bearer ([0-9a-f]{64})$/.exec(h);
  return m ? m[1] : null;
}

function displayName(from) {
  if (!from) return null;
  if (from.username) return '@' + from.username;
  return [from.first_name, from.last_name].filter(Boolean).join(' ') || null;
}

function randomCode(n) {
  const bytes = crypto.getRandomValues(new Uint8Array(n));
  return Array.from(bytes, (b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('');
}

function randomHex(nBytes) {
  return Array.from(crypto.getRandomValues(new Uint8Array(nBytes)), (b) => b.toString(16).padStart(2, '0')).join('');
}

async function sha256(s) {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return Array.from(new Uint8Array(d), (b) => b.toString(16).padStart(2, '0')).join('');
}

const nowSec = () => Math.floor(Date.now() / 1000);

const json = (obj, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { 'content-type': 'application/json; charset=utf-8' } });
