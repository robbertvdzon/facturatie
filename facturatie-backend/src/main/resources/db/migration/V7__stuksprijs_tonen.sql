-- Of onder elke factuurregel de stuksprijs staat (in Rompslomp een keuze per lay-out).
alter table company add column show_unit_price boolean not null default true;
