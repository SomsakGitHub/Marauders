-- Chat between two people. The Worker decides on every send who may write (a follow each way and no block), so nothing
-- here checks that. chat_conversations holds one row per pair, with the two account ids in a fixed order (user_low is
-- the smaller id, user_high the larger), so a pair can never be stored twice. chat_messages holds what they wrote. Only
-- the sender's original text is stored (`body`, 1 to 1000 characters counted in Unicode code points, as the Worker and
-- the app count them), because each reader's iPhone translates it. `language` is the base language the sender's iPhone
-- detected, or NULL when unknown (the app sends none yet). `client_id` is made by the app for each message, so a send
-- that is repeated after a lost answer stores nothing twice.
-- Unread: a conversation is unread for a person when its last message is from the other person and is newer than that
-- person's read marker (low_read_at for user_low, high_read_at for user_high, NULL when they have read nothing yet).
-- That keeps the inbox and the unread count to single index reads. Rows go with either person's account.

CREATE TABLE IF NOT EXISTS chat_conversations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_low UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    user_high UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_message_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_sender_user_id UUID NOT NULL,                       -- one of the pair: who wrote the newest message
    low_read_at TIMESTAMPTZ,                                 -- user_low has read everything up to this time, NULL when nothing
    high_read_at TIMESTAMPTZ,                                -- the same for user_high
    UNIQUE (user_low, user_high),
    CONSTRAINT chat_conversations_pair_ordered CHECK (user_low < user_high),
    CONSTRAINT chat_conversations_sender_in_pair CHECK (last_sender_user_id IN (user_low, user_high))
);

-- The inbox of a person, newest conversation first: read once as user_low and once as user_high.
CREATE INDEX IF NOT EXISTS chat_conversations_low_last_idx ON chat_conversations (user_low, last_message_at DESC);
CREATE INDEX IF NOT EXISTS chat_conversations_high_last_idx ON chat_conversations (user_high, last_message_at DESC);

CREATE TABLE IF NOT EXISTS chat_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    conversation_id UUID NOT NULL REFERENCES chat_conversations (id) ON DELETE CASCADE,
    sender_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    body TEXT NOT NULL CHECK (char_length(body) BETWEEN 1 AND 1000),
    language TEXT,
    client_id UUID NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (conversation_id, sender_user_id, client_id)
);

-- A conversation's messages, newest first, paged by (created_at, id).
CREATE INDEX IF NOT EXISTS chat_messages_conversation_created_idx ON chat_messages (conversation_id, created_at DESC, id DESC);
