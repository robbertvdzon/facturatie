-- Briefpapier: een paginavullende achtergrond voor de factuur-PDF, en een eigen betaaltekst.
alter table company add column background_image bytea;
alter table company add column background_type varchar(40) not null default '';
alter table company add column payment_text text not null default '';
