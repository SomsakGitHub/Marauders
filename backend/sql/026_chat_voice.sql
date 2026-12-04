-- Voice messages in chat. A voice message is a chat_messages row that also holds `audio_key` (the object in the media
-- bucket, chat-audio/<uuid>.m4a, named by the Worker for each upload) and `audio_duration_ms` (1 to 60000). Its `body`
-- is the transcript, 0 to 3000 characters, where '' means audio only. A text message stays exactly as it was: no key,
-- no length, a body of 1 to 1000 characters. One CHECK, chat_messages_content_check, says both.
-- The voice branch writes `audio_duration_ms IS NOT NULL` out: a CHECK accepts a NULL result, and BETWEEN on a missing
-- length is NULL, so without it a row with a key and no length would get through.
-- Additive and re-runnable: the two columns are added IF NOT EXISTS, and each check is dropped IF EXISTS before the new
-- one is added, so a second run changes nothing. No data is lost or changed: every existing row is a text message and
-- already passes the new check. The old inline CHECK on `body` (from 025) is dropped by the name Postgres gives it by
-- default, chat_messages_body_check. That name is expected, not yet confirmed: the PGlite run must show it before this
-- runs on production, because under any other name that first DROP would do nothing and the old check would stay.

ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS audio_key TEXT;
ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS audio_duration_ms INTEGER;
ALTER TABLE chat_messages DROP CONSTRAINT IF EXISTS chat_messages_body_check;
ALTER TABLE chat_messages DROP CONSTRAINT IF EXISTS chat_messages_content_check;
ALTER TABLE chat_messages ADD CONSTRAINT chat_messages_content_check CHECK (
    (audio_key IS NULL AND audio_duration_ms IS NULL AND char_length(body) BETWEEN 1 AND 1000)
 OR (audio_key IS NOT NULL AND audio_duration_ms IS NOT NULL
     AND audio_duration_ms BETWEEN 1 AND 60000 AND char_length(body) BETWEEN 0 AND 3000));
