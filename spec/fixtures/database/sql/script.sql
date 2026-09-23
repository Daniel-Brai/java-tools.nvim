-- first
select * from users u where u.name = 'a;b';

insert into t values ('it''s; fine');
create function f() returns int as $$ begin return 1; end $$ language plpgsql;
/* only a comment; */
select 1
