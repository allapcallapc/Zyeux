-- The party's guests. Every guest can show up as an answer choice; guests
-- with an eye photo (photo_key set) also get a question of their own.
-- The photo itself lives in R2 (the PHOTOS bucket) under photo_key
-- ("eyes/<uuid>"); a new photo gets a new key, so its URL can be cached
-- forever.
create table people (
  id integer primary key autoincrement,
  name text not null unique collate nocase,
  photo_key text,
  photo_content_type text,
  created_at text not null default (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
