-- The admin now uploads the FULL face photo; the app crops the eyes out of
-- it in the browser and uploads that crop too, and the game shows the eyes
-- inside a Christmas character. The full face is only shown at the reveal.
--
--   photo_key  = the cropped eyes (what players see during the question)
--   face_key   = the full face photo (shown at the reveal)
--   eye_rect   = where the eyes are in the face photo, as JSON
--                {"x","y","w","h"} in fractions of its width/height, so
--                the crop can be adjusted later
--   character  = which Christmas character the eyes peek through
--                (snowman, gingerbread...); null = random each game
alter table questions add column face_key text;
alter table questions add column face_content_type text;
alter table questions add column eye_rect text;
alter table questions add column character text;

-- Photos uploaded so far were full faces: keep them as the face. Their
-- eyes stay the whole photo until the admin crops them (eye_rect null).
update questions set face_key = photo_key, face_content_type = photo_content_type
where photo_key is not null;
