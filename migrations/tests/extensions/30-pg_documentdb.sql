BEGIN;
do $$
begin
    if exists (select 1 from pg_available_extensions where name = 'documentdb') then
        if not exists (select 1 from pg_extension where extname = 'documentdb') then
            create extension if not exists documentdb with schema "extensions" cascade;
        end if;
    end if;
end $$;
ROLLBACK;
