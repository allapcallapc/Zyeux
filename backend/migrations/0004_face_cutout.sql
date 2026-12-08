-- The face cut out of the face photo (transparent PNG, no background, no
-- hair), made in the browser: what's pasted on the character's head at the
-- reveal. Null on questions from before it existed (the admin screen makes
-- one in the background).
alter table questions add column cutout_key text;
alter table questions add column cutout_content_type text;
