-- The photos of a photo post, in the order they are shown: a JSON array of 1 to 10 https URLs. NULL for a clip, and for every
-- row stored before this column existed. stream_url holds the first photo, so a post always has one. Re-runnable: the column
-- is added IF NOT EXISTS, and the check is dropped and added again, the way migrations 005, 007, 009, 011, 014 and 026 do.
-- The check is a CASE so that no order of evaluation can ask for the length of a value that is not an array, and a JSON null
-- is refused (a clip stores SQL NULL). No comment here may contain a semicolon, because the migration runner cuts the file
-- on semicolons before it removes the comments.

ALTER TABLE feed_videos ADD COLUMN IF NOT EXISTS photo_urls JSONB;

ALTER TABLE feed_videos DROP CONSTRAINT IF EXISTS feed_videos_photo_urls_check;

ALTER TABLE feed_videos ADD CONSTRAINT feed_videos_photo_urls_check CHECK (CASE WHEN photo_urls IS NULL THEN true WHEN jsonb_typeof(photo_urls) = 'array' THEN jsonb_array_length(photo_urls) BETWEEN 1 AND 10 ELSE false END);
