alter table users rename column password to password_hash;
alter table users add column enabled boolean not null default true, drop column legacy;
alter table users alter column password_hash type varchar(500);
alter table users alter column password_hash set not null;
create unique index ux_users_hash on users (password_hash);
