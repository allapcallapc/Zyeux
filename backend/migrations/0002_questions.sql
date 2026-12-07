-- No more guest list: a question holds everything it needs - an eye photo,
-- the right name and the other names offered as choices. The person in a
-- photo doesn't have to be at the party, and players are separate (they
-- type a name when they join a game).
create table questions (
  id integer primary key autoincrement,
  answer text not null,
  -- JSON array of the other names offered as choices (at most 3). Empty:
  -- picked at random, when a game starts, from the other questions' names.
  choices text not null default '[]',
  -- The photo lives in R2 under photo_key ("eyes/<uuid>"), as before.
  photo_key text,
  photo_content_type text,
  created_at text not null default (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

-- Every photo already uploaded on a guest becomes a question about them.
insert into questions (answer, photo_key, photo_content_type)
select name, photo_key, photo_content_type from people where photo_key is not null;

drop table people;
