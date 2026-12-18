-- Permissões explícitas da API (não depende do padrão do projeto). A RLS continua filtrando as linhas.
grant usage on schema public to anon, authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant all on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant execute on all functions in schema public to authenticated, service_role;
revoke execute on all functions in schema public from anon;
grant execute on function public.verificar_alvara(text) to anon;
-- views com security_invoker respeitam a RLS das tabelas
grant select on public.v_estabelecimentos, public.v_panorama to authenticated;
