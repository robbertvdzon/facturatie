-- Een betaling in delen levert meerdere transactie-id's (elk 64 tekens) op.
alter table invoice alter column paid_transaction_id set data type varchar(1000);
