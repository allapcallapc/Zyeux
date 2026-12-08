-- Each question keeps a history of photos to compare: every photo with its
-- own eye box, eyes crop and cut-out. Only one is used in games
-- (questions.photo_version_id); its keys and eye_rect are copied onto the
-- question's own columns, so games keep reading the questions table.
create table question_photos (
  id integer primary key autoincrement,
  question_id integer not null,
  photo_key text,
  photo_content_type text,
  face_key text,
  face_content_type text,
  cutout_key text,
  cutout_content_type text,
  eye_rect text,
  created_at text not null default (datetime('now'))
);
create index question_photos_question on question_photos (question_id);

-- Every existing photo becomes the first (and used) entry of its question.
insert into question_photos
  (question_id, photo_key, photo_content_type, face_key, face_content_type, cutout_key, cutout_content_type, eye_rect)
select id, photo_key, photo_content_type, face_key, face_content_type, cutout_key, cutout_content_type, eye_rect
from questions
where photo_key is not null or face_key is not null;

alter table questions add column photo_version_id integer;
update questions set photo_version_id = (select p.id from question_photos p where p.question_id = questions.id);
