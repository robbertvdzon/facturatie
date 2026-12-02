-- In Rompslomp kunnen twee facturen hetzelfde nummer hebben (een factuur en de creditfactuur
-- erbij). De app bewaakt zelf dat nieuwe nummers uniek zijn; de index mag dat niet afdwingen.
drop index invoice_owner_number;
create index invoice_owner_number on invoice (owner, invoice_number);
