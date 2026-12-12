-- Groups of people whose names can be offered as wrong choices for each
-- other (the kids, the dogs...), per quiz: a JSON array of
-- {name, members: [names]}. A person can be in several groups.
alter table quizzes add column choice_groups text not null default '[]';

-- Where a question's random wrong choices come from: null = auto (the
-- person's groups, or everyone when in none), 'all' = everyone,
-- 'ungrouped' = the people in no group.
alter table questions add column random_from text;
