-- One-time pairing codes shown as a QR on the tablet (live 10 minutes).
CREATE TABLE IF NOT EXISTS pairs (
  code        TEXT PRIMARY KEY,
  token       TEXT NOT NULL,
  expires_at  INTEGER NOT NULL
);

-- Tablets. chat_id is NULL until the code is confirmed in Telegram.
CREATE TABLE IF NOT EXISTS devices (
  token        TEXT PRIMARY KEY,
  chat_id      INTEGER,
  chat_name    TEXT,
  created_at   INTEGER NOT NULL,
  linked_at    INTEGER,
  last_report  INTEGER
);

CREATE INDEX IF NOT EXISTS devices_chat ON devices(chat_id);
