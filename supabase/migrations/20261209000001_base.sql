-- =====================================================================
-- VISA — plataforma multi-município de Vigilância Sanitária
-- Esquema base. Cada linha de dado operacional pertence a um município
-- (municipio_id) e o acesso é isolado por RLS a partir de `membros`.
-- =====================================================================

create extension if not exists pgcrypto;
create extension if not exists unaccent;
create extension if not exists pg_trgm;

-- ---------------------------------------------------------------------
-- Municípios (clientes da plataforma)
-- ---------------------------------------------------------------------
create table public.municipios (
  id              uuid primary key default gen_random_uuid(),
  slug            text not null unique check (slug ~ '^[a-z0-9-]+$'),
  nome            text not null,
  uf              char(2) not null,
  codigo_ibge     char(7) unique,
  codigo_receita  char(4) not null unique,      -- código TOM usado na base CNPJ da Receita
  orgao_nome      text not null default 'Vigilância Sanitária Municipal',
  secretaria_nome text,
  brasao_url      text,
  -- assinatura padrão do alvará e parâmetros que variam por município
  responsavel_nome  text,
  responsavel_cargo text,
  validade_alvara_meses int not null default 12,
  dias_aviso_vencimento int not null default 60,
  ativo           boolean not null default true,
  criado_em       timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Usuários por município e papéis
-- ---------------------------------------------------------------------
create type public.papel as enum ('admin', 'coordenacao', 'fiscal', 'atendimento');

create table public.membros (
  user_id      uuid not null references auth.users(id) on delete cascade,
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  papel        public.papel not null,
  nome         text not null,
  matricula    text,
  ativo        boolean not null default true,
  criado_em    timestamptz not null default now(),
  primary key (user_id, municipio_id)
);

-- Super-administradores da plataforma (equipe Logos): enxergam todos os municípios.
create table public.operadores_plataforma (
  user_id uuid primary key references auth.users(id) on delete cascade
);

create or replace function public.eh_operador() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from operadores_plataforma where user_id = auth.uid())
$$;

create or replace function public.meus_municipios() returns setof uuid
language sql stable security definer set search_path = public as $$
  select municipio_id from membros where user_id = auth.uid() and ativo
  union
  select id from municipios where public.eh_operador()
$$;

create or replace function public.tem_papel(p_municipio uuid, p_papeis public.papel[])
returns boolean language sql stable security definer set search_path = public as $$
  select public.eh_operador() or exists (
    select 1 from membros
    where user_id = auth.uid() and municipio_id = p_municipio and ativo and papel = any(p_papeis)
  )
$$;

-- ---------------------------------------------------------------------
-- CNAE e risco sanitário
--   cnaes: tabela oficial (Receita), global
--   cnae_risco: classificação padrão da plataforma (revisável)
--   cnae_risco_municipio: ajuste local que prevalece sobre o padrão
-- ---------------------------------------------------------------------
create type public.risco as enum ('nao_sujeito', 'baixo', 'medio', 'alto');

create table public.cnaes (
  codigo    char(7) primary key,
  descricao text not null
);

create table public.cnae_risco (
  prefixo    text primary key check (prefixo ~ '^[0-9]{2,7}$'),  -- divisão, grupo, classe ou subclasse
  risco      public.risco not null,
  observacao text
);

create table public.cnae_risco_municipio (
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  cnae         char(7) not null references public.cnaes(codigo),
  risco        public.risco not null,
  primary key (municipio_id, cnae)
);

-- risco de um CNAE: ajuste do município > prefixo mais específico do padrão
create or replace function public.risco_cnae(p_municipio uuid, p_cnae text)
returns public.risco language sql stable set search_path = public as $$
  select coalesce(
    (select risco from cnae_risco_municipio where municipio_id = p_municipio and cnae = p_cnae),
    (select risco from cnae_risco where p_cnae like prefixo || '%' order by length(prefixo) desc limit 1),
    'nao_sujeito'::risco
  )
$$;

create or replace function public.risco_ordem(r public.risco) returns int
language sql immutable as $$
  select case r when 'alto' then 3 when 'medio' then 2 when 'baixo' then 1 else 0 end
$$;

-- ---------------------------------------------------------------------
-- Estabelecimentos
-- ---------------------------------------------------------------------
create table public.estabelecimentos (
  id               uuid primary key default gen_random_uuid(),
  municipio_id     uuid not null references public.municipios(id) on delete cascade,
  cnpj             char(14),
  razao_social     text,
  nome_fantasia    text,
  situacao_receita text,              -- 01 nula, 02 ativa, 03 suspensa, 04 inapta, 08 baixada
  data_situacao    date,
  data_abertura    date,
  matriz           boolean,
  porte            text,
  cnae_principal   char(7) references public.cnaes(codigo),
  cnaes_secundarios char(7)[] not null default '{}',
  logradouro       text,
  numero           text,
  complemento      text,
  bairro           text,
  cep              char(8),
  telefone         text,
  email            text,
  area_m2          numeric(10,2),
  -- risco calculado a partir dos CNAEs; pode ser fixado manualmente
  risco            public.risco not null default 'nao_sujeito',
  risco_manual     boolean not null default false,
  origem           text not null default 'manual' check (origem in ('receita', 'planilha', 'manual')),
  atualizado_receita_em date,
  observacoes      text,
  criado_em        timestamptz not null default now(),
  atualizado_em    timestamptz not null default now(),
  unique (municipio_id, cnpj)
);
create index on public.estabelecimentos (municipio_id, risco);
create index estabelecimentos_busca_idx on public.estabelecimentos
  using gin ((coalesce(nome_fantasia,'') || ' ' || coalesce(razao_social,'') || ' ' || coalesce(cnpj,'')) gin_trgm_ops);

-- maior risco entre CNAE principal e secundários
create or replace function public.calcular_risco_estabelecimento() returns trigger
language plpgsql set search_path = public as $$
declare r risco := 'nao_sujeito'; c text; x risco;
begin
  new.atualizado_em := now();
  if new.risco_manual then return new; end if;
  foreach c in array (array[new.cnae_principal] || new.cnaes_secundarios) loop
    continue when c is null;
    x := risco_cnae(new.municipio_id, c);
    if risco_ordem(x) > risco_ordem(r) then r := x; end if;
  end loop;
  new.risco := r;
  return new;
end $$;

create trigger estabelecimentos_risco before insert or update of cnae_principal, cnaes_secundarios, risco_manual, risco
  on public.estabelecimentos for each row execute function public.calcular_risco_estabelecimento();

-- ---------------------------------------------------------------------
-- Veículos transportadores
-- ---------------------------------------------------------------------
create table public.veiculos (
  id                 uuid primary key default gen_random_uuid(),
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  estabelecimento_id uuid references public.estabelecimentos(id) on delete set null,
  placa              text not null,
  descricao          text,
  tipo_carga         text not null default 'alimentos' check (tipo_carga in ('alimentos', 'produtos_saude', 'misto')),
  refrigerado        boolean not null default false,
  proprietario_nome  text,
  proprietario_doc   text,
  criado_em          timestamptz not null default now(),
  unique (municipio_id, placa)
);

-- ---------------------------------------------------------------------
-- Taxas (cada município cadastra as do seu Código Tributário)
-- ---------------------------------------------------------------------
create table public.taxas (
  id           uuid primary key default gen_random_uuid(),
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  codigo       text not null,
  descricao    text not null,
  base_legal   text,
  aplica_a     text not null check (aplica_a in ('estabelecimento', 'veiculo')),
  cobranca     text not null check (cobranca in ('abertura', 'anual', 'renovacao', 'por_evento')),
  calculo      text not null default 'fixo' check (calculo in ('fixo', 'por_m2')),
  valor        numeric(12,2) not null,
  riscos       public.risco[] not null default '{baixo,medio,alto}',
  ativa        boolean not null default true,
  unique (municipio_id, codigo)
);

-- ---------------------------------------------------------------------
-- Licenças / alvarás sanitários
--   Encadeados por hash (cada alvará inclui o hash do anterior do mesmo
--   município): qualquer alteração retroativa quebra a cadeia.
-- ---------------------------------------------------------------------
create table public.licencas (
  id                 uuid primary key default gen_random_uuid(),
  seq                bigint generated always as identity unique,  -- ordem de registro (base da cadeia)
  municipio_id       uuid not null references public.municipios(id) on delete restrict,
  estabelecimento_id uuid references public.estabelecimentos(id) on delete restrict,
  veiculo_id         uuid references public.veiculos(id) on delete restrict,
  numero             int not null,
  ano                int not null,
  emitida_em         timestamptz not null default now(),
  valida_ate         date not null,
  situacao           text not null default 'vigente' check (situacao in ('vigente', 'cancelada')),
  motivo_cancelamento text,
  atividades         text,
  codigo_verificacao text not null unique,
  hash               text not null,
  hash_anterior      text,
  emitida_por        uuid references auth.users(id),
  check ((estabelecimento_id is null) <> (veiculo_id is null)),
  unique (municipio_id, ano, numero)
);
create index on public.licencas (estabelecimento_id, valida_ate desc);
create index on public.licencas (veiculo_id, valida_ate desc);

-- Hash de um alvará. Datas em texto fixo (UTC/ISO) para não depender do fuso da sessão.
create or replace function public.hash_licenca(
  p_anterior text, p_municipio uuid, p_ano int, p_numero int, p_estab uuid, p_veic uuid,
  p_emitida timestamptz, p_valida date, p_codigo text
) returns text language sql immutable set search_path = public, extensions as $$
  select encode(digest(concat_ws('|',
    coalesce(p_anterior, 'GENESIS'), p_municipio::text, p_ano::text, p_numero::text,
    coalesce(p_estab::text, ''), coalesce(p_veic::text, ''),
    to_char(p_emitida at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    to_char(p_valida, 'YYYY-MM-DD'), p_codigo), 'sha256'), 'hex')
$$;

create or replace function public.preparar_licenca() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare ant text;
begin
  perform pg_advisory_xact_lock(hashtext('licenca:' || new.municipio_id::text));
  new.emitida_em := now();                       -- data de emissão é sempre a do servidor
  new.situacao := 'vigente';
  new.motivo_cancelamento := null;
  new.ano := extract(year from new.emitida_em at time zone 'America/Sao_Paulo')::int;
  select coalesce(max(numero), 0) + 1 into new.numero from licencas
   where municipio_id = new.municipio_id and ano = new.ano;
  select hash into ant from licencas where municipio_id = new.municipio_id
   order by seq desc limit 1;
  new.hash_anterior := ant;
  new.codigo_verificacao := upper(substr(encode(gen_random_bytes(8), 'hex'), 1, 4) || '-' ||
                                  substr(encode(gen_random_bytes(8), 'hex'), 1, 4) || '-' ||
                                  substr(encode(gen_random_bytes(8), 'hex'), 1, 4));
  new.emitida_por := coalesce(auth.uid(), new.emitida_por);
  new.hash := hash_licenca(ant, new.municipio_id, new.ano, new.numero, new.estabelecimento_id, new.veiculo_id,
                           new.emitida_em, new.valida_ate, new.codigo_verificacao);
  return new;
end $$;

create trigger licencas_preparar before insert on public.licencas
  for each row execute function public.preparar_licenca();

-- alvará emitido não muda: só pode ser cancelado
create or replace function public.proteger_licenca() returns trigger
language plpgsql as $$
begin
  if (new.situacao, new.motivo_cancelamento) is distinct from (old.situacao, old.motivo_cancelamento)
     and row(new.id, new.municipio_id, new.estabelecimento_id, new.veiculo_id, new.numero, new.ano, new.emitida_em,
             new.valida_ate, new.codigo_verificacao, new.hash, new.hash_anterior)
     is not distinct from row(old.id, old.municipio_id, old.estabelecimento_id, old.veiculo_id, old.numero, old.ano,
             old.emitida_em, old.valida_ate, old.codigo_verificacao, old.hash, old.hash_anterior)
     and old.situacao = 'vigente' and new.situacao = 'cancelada' and new.motivo_cancelamento is not null then
    return new;
  end if;
  raise exception 'Alvará emitido não pode ser alterado; apenas cancelado com motivo.';
end $$;

create trigger licencas_imutavel before update on public.licencas
  for each row execute function public.proteger_licenca();
create trigger licencas_sem_delete before delete on public.licencas
  for each row execute function public.proteger_licenca();

-- ---------------------------------------------------------------------
-- Fiscalização: inspeções, autos e denúncias
-- ---------------------------------------------------------------------
create table public.inspecoes (
  id                 uuid primary key default gen_random_uuid(),
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  estabelecimento_id uuid references public.estabelecimentos(id) on delete cascade,
  veiculo_id         uuid references public.veiculos(id) on delete cascade,
  fiscal_id          uuid references auth.users(id),
  realizada_em       timestamptz not null default now(),
  motivo             text not null default 'rotina' check (motivo in ('rotina', 'licenciamento', 'denuncia', 'retorno')),
  resultado          text not null check (resultado in ('satisfatorio', 'com_exigencias', 'interditado', 'nao_localizado', 'fechado')),
  exigencias         text,
  prazo_exigencias   date,
  observacoes        text,
  fotos              text[] not null default '{}',
  latitude           double precision,
  longitude          double precision,
  id_offline         text unique,   -- gerado no celular; evita duplicar ao sincronizar
  criado_em          timestamptz not null default now(),
  check ((estabelecimento_id is null) <> (veiculo_id is null))
);
create index on public.inspecoes (estabelecimento_id, realizada_em desc);

create table public.autos (
  id                 uuid primary key default gen_random_uuid(),
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  inspecao_id        uuid references public.inspecoes(id) on delete set null,
  estabelecimento_id uuid references public.estabelecimentos(id) on delete cascade,
  tipo               text not null check (tipo in ('notificacao', 'infracao', 'interdicao', 'apreensao')),
  numero             text,
  descricao          text not null,
  base_legal         text,
  prazo              date,
  lavrado_em         timestamptz not null default now(),
  lavrado_por        uuid references auth.users(id)
);

create table public.denuncias (
  id                 uuid primary key default gen_random_uuid(),
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  estabelecimento_id uuid references public.estabelecimentos(id) on delete set null,
  descricao          text not null,
  local_informado    text,
  recebida_em        timestamptz not null default now(),
  situacao           text not null default 'aberta' check (situacao in ('aberta', 'apurando', 'procedente', 'improcedente'))
);

-- ---------------------------------------------------------------------
-- Importações (registro de cada carga da Receita/planilha)
-- ---------------------------------------------------------------------
create table public.importacoes (
  id           uuid primary key default gen_random_uuid(),
  municipio_id uuid references public.municipios(id) on delete cascade,
  fonte        text not null,
  referencia   text,             -- ex.: 2026-11
  novos        int not null default 0,
  atualizados  int not null default 0,
  encerrados   int not null default 0,
  iniciada_em  timestamptz not null default now(),
  concluida_em timestamptz
);
