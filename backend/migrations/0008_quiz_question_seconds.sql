-- How long players have to answer, per quiz (was picked when starting a game).
alter table quizzes add column question_seconds integer not null default 20;
