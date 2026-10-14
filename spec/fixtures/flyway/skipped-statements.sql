CREATE OR REPLACE FUNCTION touch() RETURNS trigger AS $$
BEGIN NEW.updated_at = now(); RETURN NEW; END;
$$ LANGUAGE plpgsql;
CREATE TABLE a (id int primary key);
INSERT INTO a VALUES (1);
CREATE TABLE b (id int primary key);
