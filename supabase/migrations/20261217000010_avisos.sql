-- Um aviso por licença. O envio externo é opcional.
create table if not exists public.avisos_vencimento(
 licenca_id uuid primary key references public.licencas,
 municipio_id uuid not null references public.municipios,
 reservado_em timestamptz not null default now(),
 enviado_em timestamptz
);
alter table public.avisos_vencimento enable row level security;
revoke all on public.avisos_vencimento from public,anon,authenticated;
grant select,insert,update on public.avisos_vencimento to service_role;
