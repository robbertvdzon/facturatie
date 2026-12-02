-- Elke gebruiker (owner = e-mailadres van de Google-login) heeft een eigen administratie.

create table company (
    owner             varchar(200) primary key,
    name              varchar(200) not null default '',
    address           varchar(200) not null default '',
    postcode          varchar(20)  not null default '',
    city              varchar(100) not null default '',
    vat_number        varchar(40)  not null default '',
    kvk_number        varchar(40)  not null default '',
    phone             varchar(40)  not null default '',
    email             varchar(200) not null default '',
    iban              varchar(40)  not null default '',
    bic               varchar(20)  not null default '',
    payment_term_days integer      not null default 30,
    -- Rekening waarop de facturen betaald worden (voor de betaalcontrole); leeg = iban.
    bank_iban         varchar(40)  not null default '',
    mail_subject      varchar(300) not null default '',
    mail_body         text         not null default ''
);

create table contact (
    id           varchar(36) primary key,
    owner        varchar(200) not null,
    company_name varchar(200) not null default '',
    contact_name varchar(200) not null default '',
    address      varchar(200) not null default '',
    postcode     varchar(20)  not null default '',
    city         varchar(100) not null default '',
    country      varchar(100) not null default '',
    email        varchar(200) not null default '',
    vat_number   varchar(40)  not null default '',
    kvk_number   varchar(40)  not null default '',
    external_id  varchar(100) not null default '',
    created_at   timestamp    not null
);
create index contact_owner on contact (owner);

create table invoice (
    id                    varchar(36) primary key,
    owner                 varchar(200) not null,
    -- Concepten hebben nog geen nummer.
    invoice_number        varchar(40),
    definitive            boolean      not null default false,
    invoice_date          date         not null,
    due_date              date         not null,
    contact_id            varchar(36),
    -- Klantgegevens worden op de factuur vastgelegd, zodat oude facturen niet meeveranderen.
    customer_name         varchar(200) not null default '',
    customer_contact      varchar(200) not null default '',
    customer_address      varchar(200) not null default '',
    customer_postcode     varchar(20)  not null default '',
    customer_city         varchar(100) not null default '',
    customer_country      varchar(100) not null default '',
    customer_email        varchar(200) not null default '',
    description           varchar(500) not null default '',
    lines                 text         not null,
    notes                 text         not null default '',
    total_excl            numeric(14, 2) not null,
    total_vat             numeric(14, 2) not null,
    total_incl            numeric(14, 2) not null,
    credit_for            varchar(36),
    paid_on               date,
    paid_source           varchar(20),
    paid_transaction_id   varchar(100) not null default '',
    paid_note             varchar(500) not null default '',
    rejected_transactions text         not null default '',
    sent_at               timestamp,
    source                varchar(20)  not null default 'APP',
    external_id           varchar(100) not null default '',
    original_pdf          bytea,
    created_at            timestamp    not null,
    updated_at            timestamp    not null
);
create index invoice_owner_date on invoice (owner, invoice_date);
create unique index invoice_owner_number on invoice (owner, invoice_number);
