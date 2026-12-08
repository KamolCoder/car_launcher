# Incar Telegram bot (Cloudflare Worker + D1)

One shared bot delivers diagnostic reports from any tablet. The tablet does not need Telegram:
it shows a QR code `t.me/<bot>?start=<code>`, the owner scans it with a phone and taps **Start**.

## Deploy (once)

1. @BotFather → `/newbot` → get the token and the username (e.g. `IncarBot`).
   Put the username into `wrangler.toml` → `BOT_USERNAME`.
2. Cloudflare:

```bash
npm i -g wrangler
```

```bash
wrangler login
```

```bash
wrangler d1 create incar
```

   Put the returned `database_id` into `wrangler.toml`.

```bash
wrangler d1 execute incar --remote --file=schema.sql
```

```bash
wrangler secret put BOT_TOKEN
```

```bash
wrangler secret put WEBHOOK_SECRET
```

   (`WEBHOOK_SECRET` — any random string, e.g. `openssl rand -hex 24`.)

```bash
wrangler deploy
```

3. Open once in a browser: `https://incar-bot.<account>.workers.dev/setup?secret=<WEBHOOK_SECRET>`
   → `{"ok":true,...}` means the webhook is set.
4. In the app: `lib/core/config.dart` → `AppConfig.telegramApi` = your Worker URL.

Free plan limits (100k requests/day, D1 5 GB) are far above what pairing and reports use.

## API

| Method | Path | Auth | Result |
|---|---|---|---|
| POST | `/api/pair` | optional `Bearer <device token>` | `{token, code, link, expiresIn}` — new 10-min code; a known token is kept |
| GET | `/api/status` | `Bearer` | `{linked, name}` |
| POST | `/api/report` | `Bearer` | body `{text}` (Telegram HTML) → message to the linked chat; at most once per 20 s |
| POST | `/api/unlink` | `Bearer` | device removed |
| POST | `/webhook` | `X-Telegram-Bot-Api-Secret-Token` | Telegram updates: `/start <code>`, `/status`, `/stop` |

Errors: `401 unknown_device` (pair again), `409 not_linked` / `409 blocked` (user blocked the bot), `429 too_often`.
