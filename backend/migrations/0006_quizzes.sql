-- Several quizzes (e.g. the real one for the party and one for testing):
-- every question belongs to one. A game is played from one quiz.
create table quizzes (
  id integer primary key autoincrement,
  name text not null,
  created_at text not null default (datetime('now'))
);

-- The questions made so far go into a first quiz (renamed in the app).
insert into quizzes (name) values ('Mon quiz');
alter table questions add column quiz_id integer;
update questions set quiz_id = (select min(id) from quizzes);
create index questions_quiz on questions (quiz_id);
