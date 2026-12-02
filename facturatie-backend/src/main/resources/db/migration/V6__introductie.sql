-- Introductie bovenaan de factuur (boven de factuurregels), zoals in Rompslomp.
alter table invoice add column introduction text not null default '';
