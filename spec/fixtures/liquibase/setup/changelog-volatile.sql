--liquibase formatted sql
--changeset x:a runAlways:true
select 1;
--changeset x:b
select 2;
