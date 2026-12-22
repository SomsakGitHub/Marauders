-- The admin view of the map. is_admin marks an account that may read where every consenting user last was. No route
-- writes it: the owner sets it by hand in the SQL editor and takes it back the same way. admin_consent_at is when the
-- person switched location sharing on with wording that names the admin, NULL while they have not: sharing alone puts
-- nobody on the admin map. admin_location_views is the log of every list an admin was sent. It has no foreign key, so a
-- row outlives a deleted account. Re-runnable: both columns and the table are added IF NOT EXISTS.

ALTER TABLE app_users ADD COLUMN IF NOT EXISTS is_admin BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE app_users ADD COLUMN IF NOT EXISTS admin_consent_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS admin_location_views (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    admin_user_id UUID NOT NULL,
    viewed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    people_count INTEGER NOT NULL
);
