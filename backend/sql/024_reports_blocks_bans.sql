-- Reports, blocks and banned accounts. user_blocks holds one row per account that blocked another, and a block in either
-- direction hides each from the other. reports holds one row per reporter and target (exactly one of a clip, a comment
-- or a person), and a reported clip or comment stays hidden from its reporter whatever dismissed_at says.
-- banned_apple_subs lists the Apple user ids that may not sign in. Rows of user_blocks and reports go with the accounts,
-- clips and comments they name (ON DELETE CASCADE).

CREATE TABLE IF NOT EXISTS user_blocks (
    blocker_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    blocked_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (blocker_user_id, blocked_user_id),
    CONSTRAINT user_blocks_not_self CHECK (blocker_user_id <> blocked_user_id)
);
-- "who has blocked this account": the second direction of every check
CREATE INDEX IF NOT EXISTS user_blocks_blocked_idx ON user_blocks (blocked_user_id, blocker_user_id);

CREATE TABLE IF NOT EXISTS reports (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,      -- the number `reports remove 12` takes
    reporter_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    target_video_id UUID REFERENCES feed_videos (id) ON DELETE CASCADE,
    target_comment_id UUID REFERENCES comments (id) ON DELETE CASCADE,
    target_user_id UUID REFERENCES app_users (id) ON DELETE CASCADE,
    reason TEXT NOT NULL,
    note TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    dismissed_at TIMESTAMPTZ,
    CONSTRAINT reports_one_target CHECK (num_nonnulls(target_video_id, target_comment_id, target_user_id) = 1),
    CONSTRAINT reports_reason CHECK (reason IN ('spam','harassment','sexual','violence','hate','private_info','other')),
    CONSTRAINT reports_note_length CHECK (note IS NULL OR char_length(note) <= 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS reports_once_per_clip    ON reports (reporter_user_id, target_video_id)   WHERE target_video_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS reports_once_per_comment ON reports (reporter_user_id, target_comment_id) WHERE target_comment_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS reports_once_per_user    ON reports (reporter_user_id, target_user_id)    WHERE target_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS reports_open_idx ON reports (created_at) WHERE dismissed_at IS NULL;

CREATE TABLE IF NOT EXISTS banned_apple_subs (
    apple_sub TEXT PRIMARY KEY,
    handle TEXT NOT NULL,                                    -- at ban time, for the owner's reading
    banned_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
