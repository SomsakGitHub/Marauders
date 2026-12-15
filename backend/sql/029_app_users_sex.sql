-- The sex a user shows on their profile: male, female or other. Everyone who opens the profile can see it, guests included,
-- so it is NULL for every account until its owner picks one, and NULL again when they take it off. The column is nullable
-- with no default, so an account that already exists reads as having none, and the check lets NULL through. Re-runnable: the
-- column is added IF NOT EXISTS, and the check is dropped IF EXISTS before it is added again.

ALTER TABLE app_users ADD COLUMN IF NOT EXISTS sex TEXT;
ALTER TABLE app_users DROP CONSTRAINT IF EXISTS app_users_sex_check;
ALTER TABLE app_users ADD CONSTRAINT app_users_sex_check CHECK (sex IS NULL OR sex IN ('male', 'female', 'other'));
