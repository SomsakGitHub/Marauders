-- Push notifications. push_devices holds one row per iPhone that has registered its APNs device token with an account.
-- The token is the key because it belongs to one account at a time: registering it again under another account moves
-- it. It is lowercase hex of 32 to 400 characters, since Apple does not promise a length. environment says which Apple
-- host takes it: sandbox for the simulator and for builds installed from Xcode, production for TestFlight and the App
-- Store. The Worker keeps an account to its 10 most recently registered tokens and drops the older ones.
-- follow_push_log holds one row per follower and followed account, written when the Worker decides to send the
-- "started following you" push (not when Apple answers), with the time of the latest one, so that a pair is told at
-- most once in 24 hours. Rows of both tables go with the accounts they name (ON DELETE CASCADE), so account deletion
-- needs no extra step.

CREATE TABLE IF NOT EXISTS push_devices (
    -- The length is a second condition of this one CHECK, joined by AND, and not a bound inside the pattern, because
    -- PostgreSQL refuses a regex repetition count above 255.
    device_token TEXT PRIMARY KEY CHECK (device_token ~ '^[0-9a-f]+$' AND char_length(device_token) BETWEEN 32 AND 400),
    user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- The newest phones of an account: read to send a push, and to keep only the 10 most recently registered.
CREATE INDEX IF NOT EXISTS push_devices_user_idx ON push_devices (user_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS follow_push_log (
    follower_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    followed_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    last_sent_at TIMESTAMPTZ NOT NULL DEFAULT now(),         -- the 24 hours of this pair count from here
    PRIMARY KEY (follower_user_id, followed_user_id)
);
