-- Registro prospectivo das configurações. Não atribui vigência legal retroativa.
create table if not exists public.versoes_taxas (
 id bigint generated always as identity primary key,
 municipio_id uuid not null references public.municipios on delete cascade,
 taxa_id uuid not null,
 inicio timestamptz not null default clock_timestamp(),
 fim timestamptz,
 dados jsonb not null,
 usuario uuid
);
create unique index if not exists versao_atual_taxa on public.versoes_taxas(taxa_id) where fim is null;
alter table public.versoes_taxas enable row level security;
revoke all on public.versoes_taxas from public,anon,authenticated;
grant select on public.versoes_taxas to authenticated;
drop policy if exists versoes_ler on public.versoes_taxas;
create policy versoes_ler on public.versoes_taxas for select to authenticated using(municipio_id in (select public.meus_municipios()));
insert into public.versoes_taxas(municipio_id,taxa_id,dados)
select t.municipio_id,t.id,to_jsonb(t) from public.taxas t on conflict do nothing;
create or replace function public.versionar_taxa() returns trigger language plpgsql security definer set search_path=public as $$
declare agora timestamptz:=clock_timestamp();
begin
 if tg_op='UPDATE' and to_jsonb(old)=to_jsonb(new) then return new; end if;
 if tg_op<>'INSERT' then
  update versoes_taxas set fim=agora where taxa_id=old.id and fim is null;
 end if;
 if tg_op<>'DELETE' then
  insert into versoes_taxas(municipio_id,taxa_id,inicio,dados,usuario)
   values(new.municipio_id,new.id,agora,to_jsonb(new),auth.uid());
 end if;
 return null;
end $$;
drop trigger if exists versionar_taxa on public.taxas;
create trigger versionar_taxa after insert or update or delete on public.taxas for each row execute function public.versionar_taxa();
