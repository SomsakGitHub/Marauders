-- Whether a user shows "ready for sex" on their profile. Everyone who opens the profile can see it, guests included, so it
-- is off for every account until its owner turns it on, and false again when they turn it off. The column is NOT NULL with a
-- default of false, so an account that already exists reads as off. Re-runnable: the column is added IF NOT EXISTS.

ALTER TABLE app_users ADD COLUMN IF NOT EXISTS ready_for_sex BOOLEAN NOT NULL DEFAULT false;
