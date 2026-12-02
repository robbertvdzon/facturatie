-- Facturen mailen is uit de app gehaald; de bijbehorende kolommen vervallen.
alter table company drop column mail_subject;
alter table company drop column mail_body;
alter table invoice drop column sent_at;
