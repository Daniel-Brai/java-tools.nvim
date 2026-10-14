--liquibase formatted sql
--changeset dan:4
alter table users drop column age;
--rollback alter table users add column age int;
--changeset dan:5
create index idx_orders_user on orders (user_id);
