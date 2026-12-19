  -- VISA: instalação completa do banco. Cole no SQL Editor do Supabase e clique em Run.

  -- ===== migrations/20261209000001_base.sql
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

  -- ===== migrations/20261209000002_situacao_rls.sql
  -- =====================================================================
  -- Situação sanitária, fila de fiscalização, verificação pública e RLS
  -- =====================================================================

  -- ---------------------------------------------------------------------
  -- Situação de cada estabelecimento (respeita RLS de quem consulta)
  --   nao_sujeito  atividade não exige alvará
  --   encerrado    CNPJ baixado/inapto/suspenso na Receita
  --   em_dia       alvará vigente fora da janela de aviso
  --   vencendo     alvará vigente dentro da janela de aviso
  --   vencido      já teve alvará, venceu
  --   sem_alvara   nunca teve alvará
  -- ---------------------------------------------------------------------
  create or replace view public.v_estabelecimentos
  with (security_invoker = true) as
  with ult as (
    select distinct on (l.estabelecimento_id)
          l.estabelecimento_id, l.id as licenca_id, l.numero, l.ano, l.valida_ate, l.codigo_verificacao
      from public.licencas l
    where l.situacao = 'vigente' and l.estabelecimento_id is not null
    order by l.estabelecimento_id, l.valida_ate desc
  ),
  den as (
    select estabelecimento_id, count(*)::int as denuncias_abertas
      from public.denuncias where situacao in ('aberta', 'apurando') and estabelecimento_id is not null
    group by 1
  ),
  insp as (
    select distinct on (estabelecimento_id) estabelecimento_id, realizada_em, resultado, prazo_exigencias
      from public.inspecoes where estabelecimento_id is not null
    order by estabelecimento_id, realizada_em desc
  ),
  base as (
    select e.*,
          m.dias_aviso_vencimento,
          ult.licenca_id, ult.numero as alvara_numero, ult.ano as alvara_ano, ult.valida_ate, ult.codigo_verificacao,
          coalesce(den.denuncias_abertas, 0) as denuncias_abertas,
          insp.realizada_em as ultima_inspecao_em, insp.resultado as ultima_inspecao_resultado,
          insp.prazo_exigencias,
          case
            when e.risco = 'nao_sujeito' then 'nao_sujeito'
            when coalesce(e.situacao_receita, '02') <> '02' and (ult.valida_ate is null or ult.valida_ate < current_date) then 'encerrado'
            when ult.valida_ate is null then 'sem_alvara'
            when ult.valida_ate < current_date then 'vencido'
            when ult.valida_ate < current_date + m.dias_aviso_vencimento then 'vencendo'
            else 'em_dia'
          end as situacao
      from public.estabelecimentos e
      join public.municipios m on m.id = e.municipio_id
      left join ult  on ult.estabelecimento_id = e.id
      left join den  on den.estabelecimento_id = e.id
      left join insp on insp.estabelecimento_id = e.id
  )
  select base.*,
        case when situacao in ('sem_alvara', 'vencido')
              then greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date))
              else 0 end as dias_irregular,
        -- pontuação da fila: risco pesa mais; tempo irregular soma até 2 anos; denúncia aberta e
        -- exigência com prazo vencido puxam para cima
        case when situacao in ('sem_alvara', 'vencido', 'vencendo') then
          public.risco_ordem(risco) * 30
          + least(greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date)) / 30, 24) * 2
          + denuncias_abertas * 25
          + case when prazo_exigencias < current_date and ultima_inspecao_resultado = 'com_exigencias' then 15 else 0 end
          + case when situacao = 'vencendo' then -20 else 0 end
        else 0 end as prioridade
    from base;

  -- Resumo por município para o painel
  create or replace view public.v_panorama
  with (security_invoker = true) as
  select municipio_id,
        count(*) filter (where coalesce(situacao_receita, '02') = '02')                as empresas_ativas,
        count(*) filter (where situacao not in ('nao_sujeito', 'encerrado'))            as sujeitas,
        count(*) filter (where situacao = 'em_dia')                                     as em_dia,
        count(*) filter (where situacao = 'vencendo')                                   as vencendo,
        count(*) filter (where situacao = 'vencido')                                    as vencidas,
        count(*) filter (where situacao = 'sem_alvara')                                 as sem_alvara,
        count(*) filter (where situacao not in ('nao_sujeito', 'encerrado') and risco = 'alto')  as risco_alto,
        count(*) filter (where situacao not in ('nao_sujeito', 'encerrado') and risco = 'medio') as risco_medio,
        count(*) filter (where situacao not in ('nao_sujeito', 'encerrado') and risco = 'baixo') as risco_baixo,
        sum(denuncias_abertas)::int                                                     as denuncias_abertas
    from public.v_estabelecimentos
  group by municipio_id;

  -- ---------------------------------------------------------------------
  -- Verificação pública do alvará (sem login): só o necessário
  -- ---------------------------------------------------------------------
  create or replace function public.verificar_alvara(p_codigo text)
  returns table (
    valido boolean, situacao text, numero int, ano int, emitida_em timestamptz, valida_ate date,
    estabelecimento text, cnpj text, placa text, municipio text, uf text, orgao text, hash text
  ) language sql stable security definer set search_path = public as $$
    select (l.situacao = 'vigente' and l.valida_ate >= current_date),
          case when l.situacao = 'cancelada' then 'cancelado'
                when l.valida_ate < current_date then 'vencido' else 'vigente' end,
          l.numero, l.ano, l.emitida_em, l.valida_ate,
          coalesce(e.nome_fantasia, e.razao_social, v.descricao),
          e.cnpj, v.placa, m.nome, m.uf, m.orgao_nome, l.hash
      from licencas l
      join municipios m on m.id = l.municipio_id
      left join estabelecimentos e on e.id = l.estabelecimento_id
      left join veiculos v on v.id = l.veiculo_id
    where l.codigo_verificacao = upper(trim(p_codigo))
  $$;
  grant execute on function public.verificar_alvara(text) to anon, authenticated;

  -- Confere a cadeia de hashes de um município (auditoria)
  create or replace function public.auditar_cadeia(p_municipio uuid)
  returns table (licenca_id uuid, numero int, ano int, integro boolean)
  language sql stable security definer set search_path = public, extensions as $$
    select l.id, l.numero, l.ano,
          l.hash = hash_licenca(l.hash_anterior, l.municipio_id, l.ano, l.numero, l.estabelecimento_id, l.veiculo_id,
                                l.emitida_em, l.valida_ate, l.codigo_verificacao)
          and l.hash_anterior is not distinct from lag(l.hash) over (order by l.seq)
      from licencas l
    where l.municipio_id = p_municipio and p_municipio in (select meus_municipios())
    order by l.seq
  $$;

  -- ---------------------------------------------------------------------
  -- RLS
  -- ---------------------------------------------------------------------
  alter table public.municipios            enable row level security;
  alter table public.membros               enable row level security;
  alter table public.operadores_plataforma enable row level security;
  alter table public.cnaes                 enable row level security;
  alter table public.cnae_risco            enable row level security;
  alter table public.cnae_risco_municipio  enable row level security;
  alter table public.estabelecimentos      enable row level security;
  alter table public.veiculos              enable row level security;
  alter table public.taxas                 enable row level security;
  alter table public.licencas              enable row level security;
  alter table public.inspecoes             enable row level security;
  alter table public.autos                 enable row level security;
  alter table public.denuncias             enable row level security;
  alter table public.importacoes           enable row level security;

  -- municípios: membro lê o seu; admin do município edita os parâmetros
  create policy municipios_ler on public.municipios for select to authenticated
    using (id in (select public.meus_municipios()));
  create policy municipios_editar on public.municipios for update to authenticated
    using (public.tem_papel(id, '{admin}'));

  -- membros: cada um vê a equipe do seu município; admin gerencia
  create policy membros_ler on public.membros for select to authenticated
    using (municipio_id in (select public.meus_municipios()));
  create policy membros_gerir on public.membros for all to authenticated
    using (public.tem_papel(municipio_id, '{admin}'))
    with check (public.tem_papel(municipio_id, '{admin}'));

  create policy operadores_ler on public.operadores_plataforma for select to authenticated
    using (user_id = auth.uid());

  -- tabelas de referência: leitura para todos os autenticados
  create policy cnaes_ler on public.cnaes for select to authenticated using (true);
  create policy cnae_risco_ler on public.cnae_risco for select to authenticated using (true);

  create policy cnae_risco_mun_ler on public.cnae_risco_municipio for select to authenticated
    using (municipio_id in (select public.meus_municipios()));
  create policy cnae_risco_mun_gerir on public.cnae_risco_municipio for all to authenticated
    using (public.tem_papel(municipio_id, '{admin,coordenacao}'))
    with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));

  -- dados operacionais: leitura para todo membro; escrita por papel
  do $$
  declare t text;
  begin
    foreach t in array array['estabelecimentos', 'veiculos', 'inspecoes', 'autos', 'denuncias', 'licencas', 'taxas', 'importacoes'] loop
      execute format('create policy %1$s_ler on public.%1$s for select to authenticated
                      using (municipio_id in (select public.meus_municipios()))', t);
    end loop;
  end $$;

  create policy estabelecimentos_inserir on public.estabelecimentos for insert to authenticated
    with check (public.tem_papel(municipio_id, '{admin,coordenacao,atendimento,fiscal}'));
  create policy estabelecimentos_editar on public.estabelecimentos for update to authenticated
    using (public.tem_papel(municipio_id, '{admin,coordenacao,atendimento,fiscal}'));

  create policy veiculos_inserir on public.veiculos for insert to authenticated
    with check (public.tem_papel(municipio_id, '{admin,coordenacao,atendimento,fiscal}'));
  create policy veiculos_editar on public.veiculos for update to authenticated
    using (public.tem_papel(municipio_id, '{admin,coordenacao,atendimento,fiscal}'));

  create policy inspecoes_inserir on public.inspecoes for insert to authenticated
    with check (public.tem_papel(municipio_id, '{admin,coordenacao,fiscal}'));
  create policy autos_inserir on public.autos for insert to authenticated
    with check (public.tem_papel(municipio_id, '{admin,coordenacao,fiscal}'));

  create policy denuncias_inserir on public.denuncias for insert to authenticated
    with check (public.tem_papel(municipio_id, '{admin,coordenacao,atendimento,fiscal}'));
  create policy denuncias_editar on public.denuncias for update to authenticated
    using (public.tem_papel(municipio_id, '{admin,coordenacao,fiscal}'));

  -- alvará: só coordenação/admin emite e cancela (o gatilho impede qualquer outra alteração)
  create policy licencas_emitir on public.licencas for insert to authenticated
    with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));
  create policy licencas_cancelar on public.licencas for update to authenticated
    using (public.tem_papel(municipio_id, '{admin,coordenacao}'));

  create policy taxas_gerir on public.taxas for all to authenticated
    using (public.tem_papel(municipio_id, '{admin,coordenacao}'))
    with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));

  -- fotos de inspeção: bucket privado, pasta = municipio_id
  insert into storage.buckets (id, name, public) values ('inspecoes', 'inspecoes', false)
  on conflict do nothing;

  create policy fotos_ler on storage.objects for select to authenticated
    using (bucket_id = 'inspecoes' and (storage.foldername(name))[1]::uuid in (select public.meus_municipios()));
  create policy fotos_enviar on storage.objects for insert to authenticated
    with check (bucket_id = 'inspecoes'
                and public.tem_papel(((storage.foldername(name))[1])::uuid, '{admin,coordenacao,fiscal}'));

  -- ===== migrations/20261209000003_cnae_risco_padrao.sql
  -- Classificação padrão de risco sanitário por CNAE (prefixo: divisão, classe ou subclasse).
  -- PRELIMINAR: montada a partir das atividades de interesse da vigilância sanitária
  -- (IN Anvisa nº 66/2020, Res. CIB/MA nº 88/2020). Cada município revisa e ajusta em
  -- cnae_risco_municipio, que prevalece. O prefixo mais longo vence.

  insert into public.cnae_risco (prefixo, risco, observacao) values
    -- Indústria de alimentos e bebidas
    ('10',      'alto',  'Fabricação de produtos alimentícios'),
    ('11',      'alto',  'Fabricação de bebidas'),
    ('1091102', 'medio', 'Padaria e confeitaria com predominância de produção própria'),
    ('1096100', 'medio', 'Fabricação de alimentos e pratos prontos'),
    -- Indústria de medicamentos, cosméticos, saneantes e produtos para saúde
    ('2110',    'alto',  'Fabricação de farmoquímicos'),
    ('2121',    'alto',  'Fabricação de medicamentos para uso humano'),
    ('2123',    'alto',  'Fabricação de preparações farmacêuticas'),
    ('2061',    'medio', 'Fabricação de sabões e detergentes'),
    ('2062',    'medio', 'Fabricação de produtos de limpeza'),
    ('2063',    'alto',  'Fabricação de cosméticos e perfumaria'),
    ('3250',    'alto',  'Fabricação de instrumentos e materiais médicos e odontológicos'),
    ('3600',    'alto',  'Captação, tratamento e distribuição de água'),
    -- Comércio atacadista
    ('4631',    'medio', 'Atacado de leite e laticínios'),
    ('4632',    'medio', 'Atacado de cereais e leguminosas'),
    ('4633',    'medio', 'Atacado de hortifrutigranjeiros'),
    ('4634',    'medio', 'Atacado de carnes, pescados e derivados'),
    ('4635',    'medio', 'Atacado de bebidas'),
    ('4637',    'medio', 'Atacado especializado em produtos alimentícios'),
    ('4639',    'medio', 'Atacado de produtos alimentícios em geral'),
    ('4644',    'alto',  'Atacado de medicamentos'),
    ('4645',    'medio', 'Atacado de instrumentos e materiais médico-hospitalares'),
    ('4646',    'medio', 'Atacado de cosméticos e produtos de higiene'),
    ('4649408', 'medio', 'Atacado de produtos de higiene, limpeza e conservação domiciliar'),
    ('4691',    'medio', 'Atacado de mercadorias em geral com predominância de alimentos'),
    -- Comércio varejista
    ('4711',    'medio', 'Supermercados e hipermercados'),
    ('4712',    'medio', 'Minimercados, mercearias e armazéns'),
    ('4721',    'medio', 'Padaria, confeitaria, laticínios e frios (revenda)'),
    ('4722',    'medio', 'Açougues e peixarias'),
    ('4723',    'medio', 'Comércio de bebidas'),
    ('4724',    'medio', 'Hortifrutigranjeiros'),
    ('4729',    'medio', 'Outros produtos alimentícios'),
    ('4771701', 'medio', 'Drogarias'),
    ('4771702', 'alto',  'Farmácia de manipulação'),
    ('4771703', 'medio', 'Produtos farmacêuticos homeopáticos'),
    ('4771704', 'medio', 'Medicamentos veterinários'),
    ('4772',    'baixo', 'Cosméticos, perfumaria e higiene pessoal'),
    ('4773',    'medio', 'Artigos médicos e ortopédicos'),
    ('4789005', 'baixo', 'Produtos saneantes domissanitários'),
    -- Alimentação
    ('5611',    'medio', 'Restaurantes, bares e lanchonetes'),
    ('5612',    'medio', 'Serviços ambulantes de alimentação'),
    ('5620',    'medio', 'Alimentação para eventos, coletiva e cantinas'),
    ('5510',    'baixo', 'Hotéis e similares'),
    -- Saúde
    ('8610',    'alto',  'Atendimento hospitalar'),
    ('8621',    'alto',  'Remoção de pacientes / UTI móvel'),
    ('8622',    'medio', 'Remoção de pacientes (exceto UTI móvel)'),
    ('8630',    'medio', 'Atenção ambulatorial (clínicas e consultórios)'),
    ('8630501', 'alto',  'Clínica com procedimentos cirúrgicos'),
    ('8630502', 'alto',  'Clínica com exames complementares'),
    ('8640',    'alto',  'Serviços de complementação diagnóstica e terapêutica'),
    ('8650',    'medio', 'Profissionais da saúde (exceto médicos e odontólogos)'),
    ('8690',    'medio', 'Outras atividades de atenção à saúde'),
    ('8711',    'alto',  'Instituições de longa permanência para idosos'),
    ('8712',    'medio', 'Assistência domiciliar'),
    ('8720',    'medio', 'Atenção psicossocial e a dependentes químicos'),
    ('7500',    'medio', 'Atividades veterinárias'),
    -- Serviços de interesse da saúde
    ('8122',    'medio', 'Imunização e controle de pragas urbanas'),
    ('8511',    'medio', 'Creches'),
    ('8512',    'medio', 'Pré-escola'),
    ('9313',    'baixo', 'Academias'),
    ('9601',    'baixo', 'Lavanderias'),
    ('9602',    'baixo', 'Cabeleireiros e tratamento de beleza'),
    ('9602502', 'medio', 'Estética e outros cuidados com a beleza'),
    ('9603',    'medio', 'Atividades funerárias'),
    ('9609206', 'medio', 'Tatuagem e piercing')
  on conflict (prefixo) do update set risco = excluded.risco, observacao = excluded.observacao;

  -- ===== migrations/20261209000004_permissoes.sql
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

-- =============================================================================
-- Identidade de cada prefeitura na tela de entrada ({slug}.DOMINIO_BASE):
-- brasão (municipios.brasao_url) e até 6 fotos da cidade.
-- Formato: [{"url": "https://…", "legenda": "Igreja Matriz", "credito": "Foto: Fulano"}]
-- As imagens ficam no armazenamento público "marcas" ({municipio_id}/…),
-- enviadas por scripts/marca-municipio.mjs.
-- =============================================================================
alter table public.municipios
  add column if not exists fotos_entrada jsonb not null default '[]'::jsonb
  check (jsonb_typeof(fotos_entrada) = 'array' and jsonb_array_length(fotos_entrada) <= 6);

insert into storage.buckets (id, name, public)
values ('marcas', 'marcas', true)
on conflict (id) do nothing;

-- ===== migrations/20261212000006_cnae_cib88_taxas.sql
-- =============================================================================
-- Classificação oficial por CNAE (Resolução CIB/MA nº 88/2020) e cálculo das taxas
--
-- 1. cnae_risco passa a ser a lista oficial da Resolução CIB/MA nº 88/2020
--    (Anexos I, II e III), com a COMPETÊNCIA de cada atividade (Estado ou Município).
--    Ela substitui a classificação preliminar. Os ajustes por município
--    (cnae_risco_municipio) continuam valendo e passam a poder mudar também a competência.
--    • Anexo I   → risco alto
--    • Anexo II  → risco médio
--    • Anexo III → risco "depende de informação": entra como médio (resposta negativa).
--      Se a resposta às perguntas do Anexo IV for positiva, o risco é alto: a VISA marca
--      o risco do estabelecimento manualmente.
--    • CNAE fora da lista: baixo risco ou não sujeito, dispensado de licença
--      (Lei 13.874/2019 e Resolução CGSIM nº 57/2020) → "nao_sujeito".
-- 2. Estabelecimento com alguma atividade de competência estadual: licenciado pela
--    SUVISA/SES-MA. Nova situação "estadual" (o município não emite o alvará).
-- 3. Unidade fiscal por ano (UFIM e equivalentes), porte do estabelecimento e
--    regras de taxa por CNAE e por porte. A função taxas_devidas() calcula o que
--    cada estabelecimento paga.
-- =============================================================================

-- ---------------------------------------------------------------------
-- 1. CNAE: risco, competência e perguntas do Anexo IV
-- ---------------------------------------------------------------------
alter table public.cnae_risco
  add column if not exists competencia text not null default 'municipio'
    check (competencia in ('municipio', 'estado')),
  add column if not exists anexo text check (anexo in ('I', 'II', 'III')),
  add column if not exists perguntas int[],                  -- Anexo III: perguntas do Anexo IV
  add column if not exists fonte text;

alter table public.cnae_risco_municipio
  add column if not exists competencia text check (competencia in ('municipio', 'estado'));  -- null = segue o padrão

create table if not exists public.cnae_perguntas (
  numero   int primary key,
  pergunta text not null
);

-- a classificação preliminar sai; entra a lista oficial
delete from public.cnae_risco;

insert into public.cnae_risco (prefixo, risco, competencia, anexo, perguntas, observacao) values
  ('0892403', 'alto', 'estado', 'I', null, 'Refino e outros tratamentos do sal'),
  ('1032501', 'alto', 'estado', 'I', null, 'Fabricação de conservas de palmito'),
  ('1041400', 'alto', 'estado', 'I', null, 'Fabricação de óleos vegetais em bruto, exceto óleo de milho'),
  ('1042200', 'alto', 'estado', 'I', null, 'Fabricação de óleos vegetais refinados, exceto óleo de milho'),
  ('1053800', 'alto', 'estado', 'I', null, 'Fabricação de sorvetes e outros gelados comestíveis'),
  ('1061902', 'alto', 'estado', 'I', null, 'Fabricação de produtos do arroz'),
  ('1062700', 'alto', 'estado', 'I', null, 'Moagem de trigo e fabricação de derivados'),
  ('1065102', 'alto', 'estado', 'I', null, 'Fabricação de óleo de milho em bruto'),
  ('1065103', 'alto', 'estado', 'I', null, 'Fabricação de óleo de milho refinado'),
  ('1072401', 'alto', 'estado', 'I', null, 'Fabricação de açúcar de cana refinado'),
  ('1072402', 'alto', 'estado', 'I', null, 'Fabricação de açúcar de cereais (dextrose) e de beterraba'),
  ('1081302', 'alto', 'estado', 'I', null, 'Torrefação e moagem de café'),
  ('1082100', 'alto', 'estado', 'I', null, 'Fabricação de produtos à base de café'),
  ('1091101', 'alto', 'estado', 'I', null, 'Fabricação de produtos de panificação industrial'),
  ('1099602', 'alto', 'estado', 'I', null, 'Fabricação de pós alimentícios'),
  ('1099603', 'alto', 'estado', 'I', null, 'Fabricação de fermentos e leveduras'),
  ('1099606', 'alto', 'estado', 'I', null, 'Fabricação de adoçantes naturais e artificiais'),
  ('1099607', 'alto', 'estado', 'I', null, 'Fabricação de alimentos dietéticos e complementos alimentares'),
  ('1099699', 'alto', 'estado', 'I', null, 'Fabricação de outros produtos alimentícios não especificados anteriormente'),
  ('1121600', 'alto', 'estado', 'I', null, 'Fabricação de águas envasadas'),
  ('1122404', 'alto', 'estado', 'I', null, 'Fabricação de bebidas isotônicas'),
  ('1122499', 'alto', 'estado', 'I', null, 'Fabricação de outras bebidas não alcoólicas não especificadas anteriormente'),
  ('1742701', 'alto', 'estado', 'I', null, 'Fabricação de fraldas descartáveis'),
  ('1742702', 'alto', 'estado', 'I', null, 'Fabricação de absorventes higiênicos'),
  ('2052500', 'alto', 'estado', 'I', null, 'Fabricação de desinfestantes domissanitários'),
  ('2061400', 'alto', 'estado', 'I', null, 'Fabricação de sabões e detergentes sintéticos'),
  ('2062200', 'alto', 'estado', 'I', null, 'Fabricação de produtos de limpeza e polimento'),
  ('2063100', 'alto', 'estado', 'I', null, 'Fabricação de cosméticos, produtos de perfumaria e de higiene pessoal'),
  ('2110600', 'alto', 'estado', 'I', null, 'Fabricação de produtos farmoquímicos'),
  ('2121101', 'alto', 'estado', 'I', null, 'Fabricação de medicamentos alopáticos para uso humano'),
  ('2121102', 'alto', 'estado', 'I', null, 'Fabricação de medicamentos homeopáticos para uso humano'),
  ('2121103', 'alto', 'estado', 'I', null, 'Fabricação de medicamentos fitoterápicos para uso humano'),
  ('2123800', 'alto', 'estado', 'I', null, 'Fabricação de preparações farmacêuticas'),
  ('2660400', 'alto', 'estado', 'I', null, 'Fabricação de aparelhos eletromédicos e eletroterapêuticos e equipamentos de irradiação'),
  ('3250701', 'alto', 'estado', 'I', null, 'Fabricação de instrumentos não eletrônicos e utensílios para uso médico, cirúrgico, odontológico e de laboratório'),
  ('3250702', 'alto', 'estado', 'I', null, 'Fabricação de mobiliário para uso médico, cirúrgico, odontológico e de laboratório'),
  ('3250703', 'alto', 'estado', 'I', null, 'Fabricação de aparelhos e utensílios para correção de defeitos físicos e aparelhos ortopédicos em geral sob encomenda'),
  ('3250704', 'alto', 'estado', 'I', null, 'Fabricação de aparelhos e utensílios para correção de defeitos físicos e aparelhos ortopédicos em geral, exceto sob encomenda'),
  ('3250705', 'alto', 'estado', 'I', null, 'Fabricação de materiais para medicina e odontologia'),
  ('3250709', 'alto', 'municipio', 'I', null, 'Serviço de laboratório óptico'),
  ('3600602', 'alto', 'municipio', 'I', null, 'Distribuição de água por caminhões'),
  ('4639702', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos alimentícios em geral, com atividade de fracionamento e acondicionamento associada'),
  ('4644301', 'alto', 'estado', 'I', null, 'Comércio atacadista de medicamentos e drogas de uso humano'),
  ('4645101', 'alto', 'estado', 'I', null, 'Comércio atacadista de instrumentos e materiais para uso médico, cirúrgico, hospitalar e de laboratórios'),
  ('4645102', 'alto', 'estado', 'I', null, 'Comércio atacadista de próteses e artigos de ortopedia'),
  ('4645103', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos odontológicos'),
  ('4646001', 'alto', 'estado', 'I', null, 'Comércio atacadista de cosméticos e produtos de perfumaria'),
  ('4646002', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos de higiene pessoal'),
  ('4649408', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos de higiene, limpeza e conservação domiciliar'),
  ('4649409', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos de higiene, limpeza e conservação domiciliar, com atividade de fracionamento e acondicionamento associada'),
  ('4771701', 'alto', 'municipio', 'I', null, 'Comércio varejista de produtos farmacêuticos, sem manipulação de fórmulas'),
  ('4771702', 'alto', 'estado', 'I', null, 'Comércio varejista de produtos farmacêuticos, com manipulação de fórmulas'),
  ('4771703', 'alto', 'municipio', 'I', null, 'Comércio varejista de produtos farmacêuticos homeopáticos'),
  ('5620101', 'alto', 'municipio', 'I', null, 'Fornecimento de alimentos preparados preponderantemente para empresas'),
  ('8122200', 'alto', 'municipio', 'I', null, 'Imunização e controle de pragas urbanas'),
  ('8511200', 'alto', 'municipio', 'I', null, 'Educação infantil - creche'),
  ('8610101', 'alto', 'estado', 'I', null, 'Atividades de atendimento hospitalar, exceto pronto socorro e unidades para atendimento a urgências'),
  ('8610102', 'alto', 'estado', 'I', null, 'Atividades de atendimento em pronto socorro e unidades hospitalares para atendimento a urgências'),
  ('8621601', 'alto', 'estado', 'I', null, 'Uti móvel'),
  ('8621602', 'alto', 'municipio', 'I', null, 'Serviços móveis de atendimento a urgências, exceto por UTI móvel'),
  ('8630501', 'alto', 'estado', 'I', null, 'Atividade médica ambulatorial com recursos para realização de procedimentos cirúrgicos'),
  ('8630502', 'alto', 'municipio', 'I', null, 'Atividade médica ambulatorial com recursos para realização de exames complementares'),
  ('8630504', 'alto', 'municipio', 'I', null, 'Atividade odontológica'),
  ('8630506', 'alto', 'municipio', 'I', null, 'Serviços de vacinação e imunização humana'),
  ('8630507', 'alto', 'estado', 'I', null, 'Atividades de reprodução humana assistida'),
  ('8640201', 'alto', 'estado', 'I', null, 'Laboratórios de anatomia patológica e citológica'),
  ('8640202', 'alto', 'municipio', 'I', null, 'Laboratórios clínicos'),
  ('8640203', 'alto', 'estado', 'I', null, 'Serviços de diálise e nefrologia'),
  ('8640204', 'alto', 'estado', 'I', null, 'Serviços de tomografia'),
  ('8640205', 'alto', 'estado', 'I', null, 'Serviços de diagnóstico por imagem com uso de radiação ionizante, exceto tomografia'),
  ('8640206', 'alto', 'estado', 'I', null, 'Serviços de ressonância magnética'),
  ('8640207', 'alto', 'municipio', 'I', null, 'Serviços de diagnóstico por imagem sem uso de radiação ionizante, exceto ressonância magnética'),
  ('8640208', 'alto', 'municipio', 'I', null, 'Serviços de diagnóstico por registro gráfico - ECG, EEG e outros exames análogos'),
  ('8640209', 'alto', 'estado', 'I', null, 'Serviços de diagnóstico por métodos ópticos - endoscopia e outros exames análogos'),
  ('8640210', 'alto', 'estado', 'I', null, 'Serviços de quimioterapia'),
  ('8640211', 'alto', 'estado', 'I', null, 'Serviços de radioterapia'),
  ('8640212', 'alto', 'estado', 'I', null, 'Serviços de hemoterapia'),
  ('8640213', 'alto', 'estado', 'I', null, 'Serviços de litotripcia'),
  ('8640214', 'alto', 'estado', 'I', null, 'Serviços de bancos de células e tecidos humanos'),
  ('8640299', 'alto', 'estado', 'I', null, 'Atividades de serviços de complementação diagnóstica e terapêutica não especificadas anteriormente'),
  ('8650007', 'alto', 'estado', 'I', null, 'Atividades de terapia de nutrição enteral e parenteral'),
  ('8690902', 'alto', 'estado', 'I', null, 'Atividades de banco de leite humano'),
  ('8711501', 'alto', 'municipio', 'I', null, 'Clínicas e residências geriátricas'),
  ('8711502', 'alto', 'municipio', 'I', null, 'Instituições de longa permanência para idosos'),
  ('8711503', 'alto', 'municipio', 'I', null, 'Atividades de assistência a deficientes físicos, imunodeprimidos e convalescentes'),
  ('8712300', 'alto', 'municipio', 'I', null, 'Atividades de fornecimento de infraestrutura de apoio e assistência a paciente no domicílio'),
  ('8720499', 'alto', 'estado', 'I', null, 'Atividades de assistência psicossocial e à saúde a portadores de distúrbios psíquicos, deficiência mental e dependência química e grupos similares não especificadas anteriormente'),
  ('8730101', 'alto', 'municipio', 'I', null, 'Orfanatos'),
  ('8730199', 'alto', 'municipio', 'I', null, 'Atividades de assistência social prestadas em residências coletivas e particulares não especificadas anteriormente'),
  ('9603305', 'alto', 'municipio', 'I', null, 'Serviços de somatoconservação'),
  ('9609206', 'alto', 'municipio', 'I', null, 'Serviços de tatuagem e colocação de piercing'),
  ('1091102', 'medio', 'municipio', 'II', null, 'Fabricação de produtos de padaria e confeitaria com predominância  de produção própria'),
  ('3250706', 'medio', 'municipio', 'II', null, 'Serviços de prótese dentária'),
  ('3702900', 'medio', 'municipio', 'II', null, 'Atividades relacionadas a esgoto, exceto a gestão de redes'),
  ('3811400', 'medio', 'municipio', 'II', null, 'Coleta de resíduos não perigosos'),
  ('3812200', 'medio', 'estado', 'II', null, 'Coleta de resíduos perigosos'),
  ('3821100', 'medio', 'municipio', 'II', null, 'Tratamento e disposição de resíduos não perigosos'),
  ('3822000', 'medio', 'estado', 'II', null, 'Tratamento e disposição de resíduos perigosos'),
  ('4621400', 'medio', 'municipio', 'II', null, 'Comércio atacadista de café em grão'),
  ('4622200', 'medio', 'municipio', 'II', null, 'Comércio atacadista de soja'),
  ('4623105', 'medio', 'municipio', 'II', null, 'Comércio atacadista de cacau'),
  ('4631100', 'medio', 'municipio', 'II', null, 'Comércio atacadista de leite e laticínios'),
  ('4632001', 'medio', 'municipio', 'II', null, 'Comércio atacadista de cereais e leguminosas beneficiados'),
  ('4632002', 'medio', 'municipio', 'II', null, 'Comércio atacadista de farinhas, amidos e féculas'),
  ('4633801', 'medio', 'municipio', 'II', null, 'Comércio atacadista de frutas, verduras, raízes, tubérculos, hortaliças e legumes frescos'),
  ('4633802', 'medio', 'municipio', 'II', null, 'Comércio atacadista de aves vivas e ovos'),
  ('4634601', 'medio', 'municipio', 'II', null, 'Comércio atacadista de carnes bovinas e suínas e derivados'),
  ('4634603', 'medio', 'municipio', 'II', null, 'Comércio atacadista de pescados e frutos do mar'),
  ('4634699', 'medio', 'municipio', 'II', null, 'Comércio atacadista de carnes e derivados de outros animais'),
  ('4635401', 'medio', 'municipio', 'II', null, 'Comércio atacadista de água mineral'),
  ('4635402', 'medio', 'municipio', 'II', null, 'Comércio atacadista de cerveja, chope e refrigerante'),
  ('4635499', 'medio', 'estado', 'II', null, 'Comércio atacadista de bebidas não especificadas anteriormente'),
  ('4637101', 'medio', 'municipio', 'II', null, 'Comércio atacadista de café torrado, moído e solúvel'),
  ('4637102', 'medio', 'municipio', 'II', null, 'Comércio atacadista de açúcar'),
  ('4637103', 'medio', 'municipio', 'II', null, 'Comércio atacadista de óleos e gorduras'),
  ('4637104', 'medio', 'municipio', 'II', null, 'Comércio atacadista de pães, bolos, biscoitos e similares'),
  ('4637105', 'medio', 'municipio', 'II', null, 'Comércio atacadista de massas alimentícias'),
  ('4637106', 'medio', 'municipio', 'II', null, 'Comércio atacadista de sorvetes'),
  ('4637107', 'medio', 'municipio', 'II', null, 'Comércio atacadista de chocolates, confeitos, balas, bombons e semelhantes'),
  ('4637199', 'medio', 'municipio', 'II', null, 'Comércio atacadista especializado em outros produtos alimentícios não especificados anteriormente'),
  ('4639701', 'medio', 'municipio', 'II', null, 'Comércio atacadista de produtos alimentícios em geral'),
  ('4691500', 'medio', 'municipio', 'II', null, 'Comércio atacadista de mercadorias em geral, com predominância de produtos alimentícios'),
  ('4711301', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em geral, com predominância de produtos alimentícios   hipermercados'),
  ('4711302', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em geral, com predominância de produtos alimentícios - supermercados'),
  ('4712100', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em geral, com predominância de produtos alimentícios - minimercados, mercearias e armazéns'),
  ('4721102', 'medio', 'municipio', 'II', null, 'Padaria e confeitaria com predominância de revenda'),
  ('4721103', 'medio', 'municipio', 'II', null, 'Comércio varejista de laticínios e frios'),
  ('4721104', 'medio', 'municipio', 'II', null, 'Comércio varejista de doces, balas, bombons e semelhantes'),
  ('4722901', 'medio', 'municipio', 'II', null, 'Comércio varejista de carnes - açougues'),
  ('4722902', 'medio', 'municipio', 'II', null, 'Peixaria'),
  ('4723700', 'medio', 'municipio', 'II', null, 'Comércio varejista de bebidas'),
  ('4724500', 'medio', 'municipio', 'II', null, 'Comércio varejista de hortifrutigranjeiros'),
  ('4729602', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em lojas de conveniência'),
  ('4729699', 'medio', 'municipio', 'II', null, 'Comércio varejista de produtos alimentícios em geral ou especializado em produtos alimentícios não especificados anteriormente'),
  ('4772500', 'medio', 'municipio', 'II', null, 'Comércio varejista de cosméticos, produtos de perfumaria e de higiene pessoal'),
  ('4773300', 'medio', 'municipio', 'II', null, 'Comércio varejista de artigos médicos e ortopédicos'),
  ('4774100', 'medio', 'municipio', 'II', null, 'Comércio varejista de artigos de óptica'),
  ('4789005', 'medio', 'municipio', 'II', null, 'Comércio varejista de produtos saneantes domissanitários'),
  ('4789099', 'medio', 'municipio', 'II', null, 'Comércio varejista de outros produtos não especificados anteriormente'),
  ('5510801', 'medio', 'municipio', 'II', null, 'Hotéis'),
  ('5510802', 'medio', 'municipio', 'II', null, 'Apart hotéis'),
  ('5510803', 'medio', 'municipio', 'II', null, 'Motéis'),
  ('5590601', 'medio', 'municipio', 'II', null, 'Albergues, exceto assistenciais'),
  ('5590603', 'medio', 'municipio', 'II', null, 'Pensões(alojamento)'),
  ('5590699', 'medio', 'municipio', 'II', null, 'Outros alojamentos não especificados anteriormente'),
  ('5611201', 'medio', 'municipio', 'II', null, 'Restaurantes e similares'),
  ('5611202', 'medio', 'municipio', 'II', null, 'Bares e outros estabelecimentos especializados em servir bebidas'),
  ('5611204', 'medio', 'municipio', 'II', null, 'Bares e outros estabelecimentos especializados em servir bebidas, sem entretenimento (substitui 5611-2/02)'),
  ('5611205', 'medio', 'municipio', 'II', null, 'Bares e outros estabelecimentos especializados em servir bebidas, com entretenimento (substitui 5611-2/02)'),
  ('5611203', 'medio', 'municipio', 'II', null, 'Lanchonetes, casas de chá, de sucos e similares'),
  ('5612100', 'medio', 'municipio', 'II', null, 'Serviços ambulantes de alimentação'),
  ('5620102', 'medio', 'municipio', 'II', null, 'Serviços de alimentação para eventos e recepções - bufê'),
  ('5620103', 'medio', 'municipio', 'II', null, 'Cantinas - serviços de alimentação privativos'),
  ('5620104', 'medio', 'municipio', 'II', null, 'Fornecimento de alimentos preparados preponderantemente para consumo domiciliar'),
  ('7729203', 'medio', 'municipio', 'II', null, 'Aluguel de material médico'),
  ('8512100', 'medio', 'municipio', 'II', null, 'Educação infantil - préescola'),
  ('8513900', 'medio', 'municipio', 'II', null, 'Ensino fundamental'),
  ('8591100', 'medio', 'municipio', 'II', null, 'Ensino de esportes'),
  ('8599699', 'medio', 'municipio', 'II', null, 'Outras atividades de ensino não especificadas anteriormente'),
  ('8622400', 'medio', 'municipio', 'II', null, 'Serviços de remoção de pacientes, exceto os serviços móveis de atendimento a urgências'),
  ('8650002', 'medio', 'municipio', 'II', null, 'Atividades de profissionais da nutrição'),
  ('8650003', 'medio', 'municipio', 'II', null, 'Atividades de psicologia e psicanálise'),
  ('8650004', 'medio', 'municipio', 'II', null, 'Atividades de fisioterapia'),
  ('8650005', 'medio', 'municipio', 'II', null, 'Atividades de terapia ocupacional'),
  ('8650006', 'medio', 'municipio', 'II', null, 'Atividades de fonoaudiologia'),
  ('8690901', 'medio', 'municipio', 'II', null, 'Atividades de práticas integrativas e complementares em saúde humana'),
  ('8690903', 'medio', 'municipio', 'II', null, 'Atividades de acupuntura'),
  ('8690904', 'medio', 'municipio', 'II', null, 'Atividades de podologia'),
  ('8711504', 'medio', 'municipio', 'II', null, 'Centros de apoio a pacientes com câncer e com AIDS'),
  ('8711505', 'medio', 'municipio', 'II', null, 'Condomínios residenciais para idosos'),
  ('8720401', 'medio', 'municipio', 'II', null, 'Atividades de centros de assistência psicossocial'),
  ('8800600', 'medio', 'municipio', 'II', null, 'Serviços de assistência social sem alojamento'),
  ('9312300', 'medio', 'municipio', 'II', null, 'Clubes sociais, esportivos e similares'),
  ('9313100', 'medio', 'municipio', 'II', null, 'Atividades de condicionamento físico'),
  ('9321200', 'medio', 'municipio', 'II', null, 'Parques de diversão e parques temáticos'),
  ('9602501', 'medio', 'municipio', 'II', null, 'Cabeleireiros, manicure e pedicure'),
  ('9603301', 'medio', 'municipio', 'II', null, 'Gestão e manutenção de cemitérios'),
  ('9603302', 'medio', 'municipio', 'II', null, 'Serviços de cremação'),
  ('9603303', 'medio', 'municipio', 'II', null, 'Serviços de sepultamento'),
  ('9603304', 'medio', 'municipio', 'II', null, 'Serviços de funerárias'),
  ('9603399', 'medio', 'municipio', 'II', null, 'Atividades funerárias e serviços relacionados não especificados anteriormente'),
  ('9609205', 'medio', 'municipio', 'II', null, 'Atividades de sauna e banhos'),
  ('9609207', 'medio', 'municipio', 'II', null, 'Alojamento de animais domésticos'),
  ('1031700', 'medio', 'estado', 'III', '{1}', 'Fabricação de conservas de frutas'),
  ('1032599', 'medio', 'estado', 'III', '{1}', 'Fabricação de conservas de legumes e outros vegetais, exceto palmito'),
  ('1043100', 'medio', 'estado', 'III', '{2}', 'Fabricação de margarina e outras gorduras vegetais e de óleos não comestíveis de animais'),
  ('1061901', 'medio', 'estado', 'III', '{3}', 'Beneficiamento de arroz'),
  ('1063500', 'medio', 'municipio', 'III', '{1}', 'Fabricação de farinha de mandioca e derivados'),
  ('1064300', 'medio', 'estado', 'III', '{1}', 'Fabricação de farinha de milho e derivados, exceto óleos de milho'),
  ('1065101', 'medio', 'estado', 'III', '{4}', 'Fabricação de amidos e féculas de vegetais'),
  ('1069400', 'medio', 'estado', 'III', '{1}', 'Moagem e fabricação de produtos de origem vegetal não especificados anteriormente'),
  ('1071600', 'medio', 'estado', 'III', '{1}', 'Fabricação de açúcar em bruto'),
  ('1081301', 'medio', 'estado', 'III', '{1}', 'Beneficiamento de café'),
  ('1092900', 'medio', 'estado', 'III', '{1}', 'Fabricação de biscoitos e bolachas'),
  ('1093701', 'medio', 'estado', 'III', '{1}', 'Fabricação de produtos derivados do cacau e de chocolates'),
  ('1093702', 'medio', 'estado', 'III', '{1}', 'Fabricação de frutas cristalizadas, balas e semelhantes'),
  ('1094500', 'medio', 'estado', 'III', '{1}', 'Fabricação de massas alimentícias'),
  ('1095300', 'medio', 'estado', 'III', '{5}', 'Fabricação de especiarias, molhos, temperos e condimentos'),
  ('1096100', 'medio', 'municipio', 'III', '{1}', 'Fabricação de alimentos e pratos prontos'),
  ('1099604', 'medio', 'municipio', 'III', '{6}', 'Fabricação de gelo comum'),
  ('1099605', 'medio', 'estado', 'III', '{1}', 'Fabricação de produtos para infusão (chá, mate, etc.)'),
  ('1122403', 'medio', 'estado', 'III', '{1}', 'Fabricação de refrescos, xaropes e pós para refrescos, exceto refrescos de frutas'),
  ('1731100', 'medio', 'estado', 'III', '{7}', 'Fabricação de embalagens de papel'),
  ('1732000', 'medio', 'estado', 'III', '{8}', 'Fabricação de embalagens de cartolina e papel cartão'),
  ('1733800', 'medio', 'estado', 'III', '{8}', 'Fabricação de chapas e de embalagens de papelão ondulado'),
  ('2014200', 'medio', 'estado', 'III', '{9}', 'Fabricação de gases industriais'),
  ('2019399', 'medio', 'estado', 'III', '{10}', 'Fabricação de outros produtos químicos inorgânicos não especificados anteriormente'),
  ('2029100', 'medio', 'estado', 'III', '{10}', 'Fabricação de produtos químicos orgânicos não especificados anteriormente'),
  ('2071100', 'medio', 'estado', 'III', '{11,12}', 'Fabricação de tintas, vernizes, esmaltes e lacas'),
  ('2091600', 'medio', 'estado', 'III', '{13,14}', 'Fabricação de adesivos e selantes'),
  ('2093200', 'medio', 'estado', 'III', '{15}', 'Fabricação de aditivos de uso industrial'),
  ('2219600', 'medio', 'estado', 'III', '{16,17}', 'Fabricação de artefatos de borracha não especificados anteriormente'),
  ('2222600', 'medio', 'estado', 'III', '{18}', 'Fabricação de embalagens de material plástico'),
  ('2312500', 'medio', 'estado', 'III', '{19}', 'Fabricação de embalagens de vidro'),
  ('2341900', 'medio', 'estado', 'III', '{20}', 'Fabricação de produtos cerâmicos refratários'),
  ('2349499', 'medio', 'estado', 'III', '{21}', 'Fabricação de produtos cerâmicos não refratários não especificados anteriormente'),
  ('2591800', 'medio', 'estado', 'III', '{22}', 'Fabricação de embalagens metálicas'),
  ('2829199', 'medio', 'estado', 'III', '{23,24,25}', 'Fabricação de outras máquinas e equipamentos de uso geral não especificados anteriormente, peças e acessórios'),
  ('3092000', 'medio', 'estado', 'III', '{26}', 'Fabricação de bicicletas e triciclos não motorizados, peças e acessórios'),
  ('3250707', 'medio', 'municipio', 'III', '{27}', 'Fabricação de artigos ópticos'),
  ('3291400', 'medio', 'municipio', 'III', '{28}', 'Fabricação de escovas, pincéis e vassouras'),
  ('3292202', 'medio', 'estado', 'III', '{29}', 'Fabricação de equipamentos e acessórios para segurança pessoal e profissional'),
  ('3299006', 'medio', 'municipio', 'III', '{30}', 'Fabricação de velas, inclusive decorativas'),
  ('4632003', 'medio', 'municipio', 'III', '{31}', 'Comércio atacadista de cereais e leguminosas beneficiados, farinhas, amidos e féculas, com atividade de fracionamento e acondicionamento associada'),
  ('4635403', 'medio', 'estado', 'III', '{32}', 'Comércio atacadista de bebidas com atividade de fracionamento e acondicionamento associada'),
  ('4664800', 'medio', 'estado', 'III', '{33}', 'Comércio atacadista de máquinas, aparelhos e equipamentos para uso odonto médico hospitalar; partes e peças'),
  ('4930201', 'medio', 'estado', 'III', '{34}', 'Transporte rodoviário de carga, exceto produtos perigosos e mudanças, municipal'),
  ('4930202', 'medio', 'estado', 'III', '{34}', 'Transporte rodoviário de carga, exceto produtos perigosos e mudanças, intermunicipal, interestadual e internacional'),
  ('5211701', 'medio', 'estado', 'III', '{35}', 'Armazéns gerais - emissão de warrant'),
  ('5211799', 'medio', 'estado', 'III', '{35}', 'Depósitos de mercadorias para terceiros, exceto armazéns gerais e guarda móveis'),
  ('6203100', 'medio', 'estado', 'III', '{36}', 'Desenvolvimento e licenciamento de programas de computador não customizáveis'),
  ('7120100', 'medio', 'estado', 'III', '{37}', 'Testes e análises técnicas'),
  ('7500100', 'medio', 'municipio', 'III', '{38}', 'Atividades veterinárias'),
  ('8129000', 'medio', 'municipio', 'III', '{39,40,41,42,43,44}', 'Atividades de limpeza não especificadas anteriormente'),
  ('8292000', 'medio', 'estado', 'III', '{45}', 'Envasamento e empacotamento sob contrato'),
  ('8630503', 'medio', 'municipio', 'III', '{46}', 'Atividade médica ambulatorial restrita a consultas'),
  ('8630599', 'medio', 'estado', 'III', '{46}', 'Atividades de atenção ambulatorial não especificadas anteriormente'),
  ('8650001', 'medio', 'municipio', 'III', '{46}', 'Atividades de enfermagem'),
  ('8650099', 'medio', 'estado', 'III', '{46}', 'Atividades de profissionais da área de saúde não especificadas anteriormente'),
  ('8690999', 'medio', 'estado', 'III', '{46}', 'Outras atividades de atenção à saúde humana não especificadas anteriormente'),
  ('9601701', 'medio', 'estado', 'III', '{47}', 'Lavanderias'),
  ('9602502', 'medio', 'municipio', 'III', '{46}', 'Atividades de estética e outros serviços de cuidados com a beleza'),
  ('9609299', 'medio', 'estado', 'III', '{46}', 'Outras atividades de serviços pessoais não especificadas anteriormente');

update public.cnae_risco set fonte = 'Resolução CIB/MA nº 88/2020, Anexo ' || anexo where fonte is null;

-- Anexo IV: perguntas que definem o risco das atividades do Anexo III
-- (resposta positiva = risco alto; negativa = risco médio)
insert into public.cnae_perguntas (numero, pergunta) values
  (1,  'O resultado do exercício da atividade econômica será diferente de produto artesanal?'),
  (2,  'O produto fabricado será comestível?'),
  (3,  'O beneficiamento do produto será industrial?'),
  (4,  'O polvilho, resultado do exercício da atividade econômica, será diferente de produto artesanal?'),
  (5,  'O resultado do exercício da atividade econômica será diferente de especiaria ou condimento desidratado produzido artesanalmente?'),
  (6,  'O gelo fabricado será para consumo humano ou entrará em contato com alimentos e bebidas?'),
  (7,  'O produto se destina a entrar em contato com alimento ou será usado para embalar produto a ser esterilizado?'),
  (8,  'O produto se destina a entrar em contato com alimento ou produto para saúde?'),
  (9,  'O gás fabricado será usado para fim terapêutico?'),
  (10, 'O resultado do exercício da atividade será produto de uso ou aplicação como aditivo de alimentos?'),
  (11, 'O resultado do exercício da atividade será utilizado para o revestimento interno de embalagens que entram em contato com alimentos?'),
  (12, 'O resultado do exercício da atividade serão tintas, vernizes, esmaltes, lacas, pigmentos e/ou corantes que utilizam precursores no processo de síntese química nestes compostos?'),
  (13, 'O resultado do exercício da atividade será utilizado para o revestimento interno de embalagens que entram em contato com alimentos?'),
  (14, 'O resultado do exercício da atividade serão adesivos, colas, decalques e selantes para uso industrial e doméstico de origem animal, vegetal e sintética que utilizam precursores no processo de síntese química destes compostos?'),
  (15, 'O resultado do exercício da atividade será aditivo alimentar ou insumo farmacêutico ou insumo para cosméticos, perfumes e produto de higiene ou insumo para indústria de produto para saúde ou insumo para saneantes?'),
  (16, 'Haverá a fabricação de preservativos?'),
  (17, 'Haverá a fabricação de luvas para procedimentos médicos, odontológicos ou hospitalares?'),
  (18, 'O resultado do exercício da atividade será embalagem de material plástico que entra em contato com alimento e/ou para diagnóstico de uso in vitro ou produto não estéril indicado para apoio a procedimentos de saúde?'),
  (19, 'Haverá a fabricação de embalagens de vidro que entram em contato com alimento?'),
  (20, 'Haverá a fabricação de produtos refratários utilizados como embalagem que entra em contato com alimento?'),
  (21, 'Haverá a fabricação de produtos cerâmicos não refratários utilizados como embalagem que entram em contato com alimento?'),
  (22, 'Haverá a fabricação de embalagens metálicas que entram em contato com alimento?'),
  (23, 'Haverá fabricação de aparelhos ou suas partes, equipamentos ou acessórios de uso ou de aplicação médica, hospitalar, odontológica ou laboratorial destinadas ao diagnóstico, prevenção, apoio, tratamento ou reabilitação da saúde, inclusive os de educação física, embelezamento e correção estética?'),
  (24, 'Haverá a fabricação de equipamentos ou aparelhos de uso ou aplicação médica, hospitalar, odontológica ou laboratorial destinadas ao diagnóstico, prevenção, apoio, tratamento ou reabilitação da saúde, inclusive os de educação física, embelezamento e correção estética?'),
  (25, 'Haverá a fabricação de esterilizadores para laboratórios, hospitais ou outros fins?'),
  (26, 'Haverá a fabricação de triciclos não motorizados, peças e acessórios que serão utilizados como produtos para saúde?'),
  (27, 'Haverá fabricação de produto para saúde?'),
  (28, 'Haverá no exercício a fabricação de escova dental?'),
  (29, 'Haverá no exercício da atividade a fabricação de artefatos de tecido não tecido para uso odonto-médico-hospitalar?'),
  (30, 'Haverá no exercício da atividade a fabricação de velas, sebo e/ou estearina utilizadas como cosmético ou saneante?'),
  (31, 'Haverá no exercício da atividade a realização de fracionamento, acondicionamento, embalagem e/ou rotulagem, consideradas etapas do processo produtivo?'),
  (32, 'Haverá a realização de atividade de engarrafamento e/ou rotulagem, consideradas etapas do processo produtivo, de água mineral?'),
  (33, 'O resultado do exercício da atividade compreenderá a comercialização de produtos para a saúde?'),
  (34, 'Haverá no exercício da atividade o transporte e/ou armazenamento de medicamento, cosmético, perfume, produto de higiene, saneante, produto para saúde, sangue, produtos que necessitam de condições especiais de temperatura e umidade?'),
  (35, 'Haverá, no exercício da atividade, o armazenamento de medicamento, cosmético, perfume, produto de higiene, saneante, produto para saúde, sangue e/ou produtos que necessitem de condições especiais de temperatura e umidade?'),
  (36, 'Haverá o desenvolvimento de softwares que realizam ou influenciam diretamente no diagnóstico, monitoramento, terapia (tratamento) para a saúde?'),
  (37, 'Haverá no exercício da atividade a análise de produto sujeito à Vigilância Sanitária?'),
  (38, 'O resultado do exercício da atividade incluirá a comercialização e/ou uso de medicamentos controlados e/ou equipamentos de diagnóstico por imagem?'),
  (39, 'Haverá no exercício da atividade o procedimento de esterilização de produtos relacionados à saúde?'),
  (40, 'Haverá a prestação de serviços de reprocessamento por gás óxido de etileno (E.T.O) ou suas misturas?'),
  (41, 'Haverá a prestação de serviços de esterilização por gás óxido de etileno ou suas misturas em hospital ou entidade a ele assemelhada?'),
  (42, 'Haverá a prestação de serviços de irradiação de alimentos por radiação ionizante?'),
  (43, 'Haverá a prestação de serviços de esterilização através de óxido de etileno (E.T.O) ou radiação ionizante?'),
  (44, 'Haverá a prestação de serviços de eliminação de micro-organismos nocivos por meio de esterilização em equipamentos médico-hospitalares e/ou outros?'),
  (45, 'Haverá, no exercício da atividade, o envasamento, fracionamento e/ou empacotamento de produtos relacionados a saúde, tais como: engarrafamento de produtos líquidos, incluindo alimentos e bebidas, empacotamento de sólidos, envasamento em aerossóis ou empacotamento de preparados farmacêuticos?'),
  (46, 'Haverá no exercício da atividade a realização de procedimentos invasivos?'),
  (47, 'O exercício da atividade compreenderá lavanderia, autônoma e independente de outro estabelecimento, que processa roupa hospitalar?')
on conflict (numero) do update set pergunta = excluded.pergunta;

-- competência de um CNAE: ajuste do município > prefixo mais específico do padrão > município
create or replace function public.competencia_cnae(p_municipio uuid, p_cnae text)
returns text language sql stable set search_path = public as $$
  select coalesce(
    (select competencia from cnae_risco_municipio where municipio_id = p_municipio and cnae = p_cnae),
    (select competencia from cnae_risco where p_cnae like prefixo || '%' order by length(prefixo) desc limit 1),
    'municipio'
  )
$$;

-- ---------------------------------------------------------------------
-- 2. Estabelecimento: competência, porte e dados para o porte
-- ---------------------------------------------------------------------
alter table public.estabelecimentos
  add column if not exists competencia text not null default 'municipio'
    check (competencia in ('municipio', 'estado')),
  add column if not exists competencia_manual boolean not null default false,
  add column if not exists capital_social numeric(16,2),          -- da Receita (usado como investimento no porte)
  add column if not exists empregados int check (empregados >= 0), -- declarado ou constatado
  add column if not exists porte_visa text
    check (porte_visa in ('minimo', 'pequeno', 'medio', 'grande', 'excepcional'));  -- fixado pela VISA; null = calculado

-- Risco = maior risco entre as atividades.
-- Competência = Estado quando a atividade principal é estadual, ou quando todas as atividades
-- sujeitas são estaduais. Atividade secundária estadual sozinha não tira o estabelecimento do município.
create or replace function public.calcular_risco_estabelecimento() returns trigger
language plpgsql set search_path = public as $$
declare
  r risco := 'nao_sujeito'; c text; x risco;
  n_mun int := 0; n_est int := 0; principal_estadual boolean := false;
begin
  new.atualizado_em := now();
  foreach c in array (array[new.cnae_principal] || new.cnaes_secundarios) loop
    continue when c is null;
    x := risco_cnae(new.municipio_id, c);
    if risco_ordem(x) > risco_ordem(r) then r := x; end if;
    if x <> 'nao_sujeito' then
      if competencia_cnae(new.municipio_id, c) = 'estado' then
        n_est := n_est + 1;
        if c = new.cnae_principal then principal_estadual := true; end if;
      else
        n_mun := n_mun + 1;
      end if;
    end if;
  end loop;
  if not new.risco_manual then new.risco := r; end if;
  if not new.competencia_manual then
    new.competencia := case when principal_estadual or (n_est > 0 and n_mun = 0) then 'estado' else 'municipio' end;
  end if;
  return new;
end $$;

drop trigger if exists estabelecimentos_risco on public.estabelecimentos;
create trigger estabelecimentos_risco
  before insert or update of cnae_principal, cnaes_secundarios, risco_manual, risco, competencia_manual, competencia
  on public.estabelecimentos for each row execute function public.calcular_risco_estabelecimento();

-- recalcula risco e competência de todos com a lista oficial
update public.estabelecimentos set cnae_principal = cnae_principal;

-- ---------------------------------------------------------------------
-- 3. Unidade fiscal por ano e porte
-- ---------------------------------------------------------------------
alter table public.municipios
  add column if not exists unidade_fiscal_sigla text,  -- ex.: UFIM
  -- faixas de porte do Código Tributário, em ordem crescente; cada faixa traz o limite máximo de
  -- cada parâmetro e a última fica sem limite. Ex.: [{"porte":"minimo","area_m2":80,"investimento":2000,"empregados":2}, …]
  add column if not exists porte_faixas jsonb
    check (porte_faixas is null or jsonb_typeof(porte_faixas) = 'array');

create table if not exists public.unidades_fiscais (
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  ano          int not null,
  valor        numeric(14,6) not null check (valor > 0),
  ato          text,                                 -- decreto que fixou o valor
  estimado     boolean not null default false,       -- calculado pelo índice, sem decreto conhecido
  observacao   text,
  primary key (municipio_id, ano)
);

-- valor da unidade fiscal no ano (o último fixado até ele); sem cadastro, 1
create or replace function public.valor_unidade_fiscal(p_municipio uuid, p_ano int default null)
returns numeric language sql stable set search_path = public as $$
  select coalesce(
    (select valor from unidades_fiscais
      where municipio_id = p_municipio
        and ano <= coalesce(p_ano, extract(year from now() at time zone 'America/Sao_Paulo')::int)
      order by ano desc limit 1),
    1)
$$;

-- posição da faixa (0 = menor) em que o valor cabe; acima de todos os limites, a última
create or replace function public.faixa_porte(p_faixas jsonb, p_campo text, p_valor numeric)
returns int language sql immutable as $$
  select coalesce(min(o - 1), jsonb_array_length(p_faixas) - 1)::int
    from jsonb_array_elements(p_faixas) with ordinality as x(el, o)
   where el ? p_campo and p_valor <= (el ->> p_campo)::numeric
$$;

-- porte pelo parâmetro que der o maior porte, entre os disponíveis (área, empregados, investimento)
create or replace function public.porte_calculado(p_municipio uuid, p_area numeric, p_empregados int, p_investimento numeric)
returns text language sql stable set search_path = public as $$
  select m.porte_faixas -> greatest(
           case when p_area > 0 then faixa_porte(m.porte_faixas, 'area_m2', p_area) end,
           case when p_empregados is not null then faixa_porte(m.porte_faixas, 'empregados', p_empregados) end,
           case when p_investimento > 0 then faixa_porte(m.porte_faixas, 'investimento', p_investimento) end
         ) ->> 'porte'
    from municipios m where m.id = p_municipio and m.porte_faixas is not null
$$;

-- ---------------------------------------------------------------------
-- 4. Taxas: regras por atividade, por porte e em unidade fiscal
--   tipo licenca / fiscalizacao: cobradas todo ano (cobranca = 'anual'). Para cada tipo vale
--     a regra cujo prefixo de CNAE é o mais específico para cada atividade; entre as atividades,
--     a de maior valor. Sem regra para nenhuma atividade, vale a regra "padrao" do tipo.
--   tipo evento: 2ª via, mudança de endereço etc. (cobradas quando acontecem)
--   tipo outra: modelo anterior, por risco e momento da cobrança
-- ---------------------------------------------------------------------
alter table public.taxas
  add column if not exists tipo text not null default 'outra'
    check (tipo in ('licenca', 'fiscalizacao', 'evento', 'outra')),
  add column if not exists em_unidade_fiscal boolean not null default false,
  add column if not exists cnaes text[] not null default '{}',   -- prefixos de CNAE a que a regra se aplica
  add column if not exists padrao boolean not null default false, -- regra do tipo quando nenhuma atividade tem regra própria
  add column if not exists valores_porte jsonb,                    -- {"minimo":70,"pequeno":100,…} quando calculo = por_porte
  add column if not exists tabela text,                            -- tabela do Código Tributário
  add column if not exists item text,                              -- item da tabela
  add column if not exists ordem int not null default 0;

alter table public.taxas drop constraint if exists taxas_calculo_check;
alter table public.taxas add constraint taxas_calculo_check check (calculo in ('fixo', 'por_m2', 'por_porte'));
alter table public.taxas drop constraint if exists taxas_porte_check;
alter table public.taxas add constraint taxas_porte_check
  check (calculo <> 'por_porte' or jsonb_typeof(valores_porte) = 'object');

-- item escolhido pela VISA para um estabelecimento (substitui o automático do mesmo tipo)
create table if not exists public.taxas_estabelecimento (
  estabelecimento_id uuid not null references public.estabelecimentos(id) on delete cascade,
  taxa_id            uuid not null references public.taxas(id) on delete cascade,
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  primary key (estabelecimento_id, taxa_id)
);

create or replace function public.taxas_devidas(p_estabelecimento uuid, p_ano int default null)
returns table (taxa_id uuid, tipo text, codigo text, descricao text, base_legal text, tabela text, item text,
               porte text, quantidade numeric, unidade text, valor numeric)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
declare
  e        estabelecimentos;
  v_uf     numeric;
  v_porte  text;
  v_renov  boolean;
  v_sigla  text;
  cn       text[];
begin
  select * into e from estabelecimentos where id = p_estabelecimento;
  if not found or e.risco = 'nao_sujeito' or e.competencia = 'estado' then return; end if;

  v_uf    := valor_unidade_fiscal(e.municipio_id, p_ano);
  v_porte := coalesce(e.porte_visa,
                      porte_calculado(e.municipio_id, e.area_m2, e.empregados, e.capital_social),
                      'minimo');
  v_renov := exists (select 1 from licencas l where l.estabelecimento_id = e.id);
  select coalesce(m.unidade_fiscal_sigla, 'UF') into v_sigla from municipios m where m.id = e.municipio_id;

  -- atividades que a VISA municipal licencia (sem nenhuma, todas: risco fixado à mão)
  select array_agg(c) into cn
    from unnest(array[e.cnae_principal] || e.cnaes_secundarios) c
   where c is not null and risco_cnae(e.municipio_id, c) <> 'nao_sujeito'
     and competencia_cnae(e.municipio_id, c) = 'municipio';
  if cn is null then
    select array_agg(c) into cn from unnest(array[e.cnae_principal] || e.cnaes_secundarios) c where c is not null;
  end if;
  cn := coalesce(cn, '{}');

  return query
  with regras as (
    select t.id, t.tipo, t.codigo, t.descricao, t.base_legal, t.tabela, t.item, t.ordem, t.cnaes, t.padrao,
           t.em_unidade_fiscal,
           case t.calculo when 'por_porte' then (t.valores_porte ->> v_porte)::numeric
                          when 'por_m2'    then t.valor * coalesce(e.area_m2, 0)
                          else t.valor end as qtd
      from taxas t
     where t.municipio_id = e.municipio_id and t.ativa and t.aplica_a = 'estabelecimento'
       and t.tipo in ('licenca', 'fiscalizacao') and t.cobranca = 'anual' and e.risco = any(t.riscos)
  ),
  fixadas as (
    select r.* from regras r
      join taxas_estabelecimento te on te.taxa_id = r.id and te.estabelecimento_id = e.id
  ),
  por_cnae as (
    select distinct on (x.c, r.tipo) r.*
      from unnest(cn) x(c)
      join regras r on exists (select 1 from unnest(r.cnaes) p where x.c like p || '%')
     order by x.c, r.tipo, (select max(length(p)) from unnest(r.cnaes) p where x.c like p || '%') desc, r.qtd desc
  ),
  escolhidas as (
    select distinct on (s.tipo) s.id, s.tipo, s.codigo, s.descricao, s.base_legal, s.tabela, s.item, s.ordem,
           s.cnaes, s.padrao, s.em_unidade_fiscal, s.qtd
      from (
        select f.*, 1 as fonte from fixadas f
        union all select p.*, 2 from por_cnae p
        union all select d.*, 3 from regras d where d.padrao
      ) s
     order by s.tipo, s.fonte, s.qtd desc
  ),
  anteriores as (
    select t.id, t.tipo, t.codigo, t.descricao, t.base_legal, t.tabela, t.item, t.ordem, t.cnaes, t.padrao,
           t.em_unidade_fiscal,
           case t.calculo when 'por_porte' then (t.valores_porte ->> v_porte)::numeric
                          when 'por_m2'    then t.valor * coalesce(e.area_m2, 0)
                          else t.valor end as qtd
      from taxas t
     where t.municipio_id = e.municipio_id and t.ativa and t.aplica_a = 'estabelecimento' and t.tipo = 'outra'
       and e.risco = any(t.riscos)
       and (t.cobranca = 'anual' or t.cobranca = case when v_renov then 'renovacao' else 'abertura' end)
  ),
  todas as (
    select * from escolhidas
    union all select * from anteriores
  )
  select s.id, s.tipo, s.codigo, s.descricao, s.base_legal, s.tabela, s.item, v_porte,
         s.qtd, case when s.em_unidade_fiscal then v_sigla else 'R$' end,
         round(s.qtd * case when s.em_unidade_fiscal then v_uf else 1 end, 2)
    from todas s
   where s.qtd is not null
   order by s.ordem, s.codigo;
end $$;

-- ---------------------------------------------------------------------
-- 5. Situação: nova "estadual" (licenciado pela SUVISA/SES-MA)
--   As views são recriadas porque estabelecimentos ganhou colunas.
-- ---------------------------------------------------------------------
drop view if exists public.v_panorama;
drop view if exists public.v_estabelecimentos;

create view public.v_estabelecimentos
with (security_invoker = true) as
with ult as (
  select distinct on (l.estabelecimento_id)
         l.estabelecimento_id, l.id as licenca_id, l.numero, l.ano, l.valida_ate, l.codigo_verificacao
    from public.licencas l
   where l.situacao = 'vigente' and l.estabelecimento_id is not null
   order by l.estabelecimento_id, l.valida_ate desc
),
den as (
  select estabelecimento_id, count(*)::int as denuncias_abertas
    from public.denuncias where situacao in ('aberta', 'apurando') and estabelecimento_id is not null
   group by 1
),
insp as (
  select distinct on (estabelecimento_id) estabelecimento_id, realizada_em, resultado, prazo_exigencias
    from public.inspecoes where estabelecimento_id is not null
   order by estabelecimento_id, realizada_em desc
),
base as (
  select e.*,
         m.dias_aviso_vencimento,
         ult.licenca_id, ult.numero as alvara_numero, ult.ano as alvara_ano, ult.valida_ate, ult.codigo_verificacao,
         coalesce(den.denuncias_abertas, 0) as denuncias_abertas,
         insp.realizada_em as ultima_inspecao_em, insp.resultado as ultima_inspecao_resultado,
         insp.prazo_exigencias,
         coalesce(e.porte_visa, public.porte_calculado(e.municipio_id, e.area_m2, e.empregados, e.capital_social))
           as porte_sanitario,
         case
           when e.risco = 'nao_sujeito' then 'nao_sujeito'
           when coalesce(e.situacao_receita, '02') <> '02' and (ult.valida_ate is null or ult.valida_ate < current_date) then 'encerrado'
           when e.competencia = 'estado' and (ult.valida_ate is null or ult.valida_ate < current_date) then 'estadual'
           when ult.valida_ate is null then 'sem_alvara'
           when ult.valida_ate < current_date then 'vencido'
           when ult.valida_ate < current_date + m.dias_aviso_vencimento then 'vencendo'
           else 'em_dia'
         end as situacao
    from public.estabelecimentos e
    join public.municipios m on m.id = e.municipio_id
    left join ult  on ult.estabelecimento_id = e.id
    left join den  on den.estabelecimento_id = e.id
    left join insp on insp.estabelecimento_id = e.id
)
select base.*,
       case when situacao in ('sem_alvara', 'vencido')
            then greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date))
            else 0 end as dias_irregular,
       -- pontuação da fila: risco pesa mais; tempo irregular soma até 2 anos; denúncia aberta e
       -- exigência com prazo vencido puxam para cima
       case when situacao in ('sem_alvara', 'vencido', 'vencendo') then
         public.risco_ordem(risco) * 30
         + least(greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date)) / 30, 24) * 2
         + denuncias_abertas * 25
         + case when prazo_exigencias < current_date and ultima_inspecao_resultado = 'com_exigencias' then 15 else 0 end
         + case when situacao = 'vencendo' then -20 else 0 end
       else 0 end as prioridade
  from base;

create view public.v_panorama
with (security_invoker = true) as
select municipio_id,
       count(*) filter (where coalesce(situacao_receita, '02') = '02')                as empresas_ativas,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual')) as sujeitas,
       count(*) filter (where situacao = 'em_dia')                                     as em_dia,
       count(*) filter (where situacao = 'vencendo')                                   as vencendo,
       count(*) filter (where situacao = 'vencido')                                    as vencidas,
       count(*) filter (where situacao = 'sem_alvara')                                 as sem_alvara,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'alto')  as risco_alto,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'medio') as risco_medio,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'baixo') as risco_baixo,
       sum(denuncias_abertas)::int                                                     as denuncias_abertas,
       count(*) filter (where situacao = 'estadual')                                   as estaduais
  from public.v_estabelecimentos
 group by municipio_id;

-- Receita estimada por situação e risco (taxas anuais de cada estabelecimento sujeito)
create or replace function public.receita_estimada(p_municipio uuid, p_ano int default null)
returns table (situacao text, risco public.risco, estabelecimentos int, valor numeric)
language sql stable set search_path = public as $$
  select v.situacao, v.risco, count(distinct v.id)::int, coalesce(sum(t.valor), 0)
    from v_estabelecimentos v
    left join lateral taxas_devidas(v.id, p_ano) t on true
   where v.municipio_id = p_municipio
     and v.situacao in ('em_dia', 'vencendo', 'vencido', 'sem_alvara')
   group by 1, 2
$$;

-- ---------------------------------------------------------------------
-- 6. RLS e permissões
-- ---------------------------------------------------------------------
alter table public.cnae_perguntas        enable row level security;
alter table public.unidades_fiscais      enable row level security;
alter table public.taxas_estabelecimento enable row level security;

drop policy if exists cnae_perguntas_ler on public.cnae_perguntas;
create policy cnae_perguntas_ler on public.cnae_perguntas for select to authenticated using (true);

drop policy if exists unidades_fiscais_ler on public.unidades_fiscais;
create policy unidades_fiscais_ler on public.unidades_fiscais for select to authenticated
  using (municipio_id in (select public.meus_municipios()));
drop policy if exists unidades_fiscais_gerir on public.unidades_fiscais;
create policy unidades_fiscais_gerir on public.unidades_fiscais for all to authenticated
  using (public.tem_papel(municipio_id, '{admin,coordenacao}'))
  with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));

drop policy if exists taxas_estabelecimento_ler on public.taxas_estabelecimento;
create policy taxas_estabelecimento_ler on public.taxas_estabelecimento for select to authenticated
  using (municipio_id in (select public.meus_municipios()));
drop policy if exists taxas_estabelecimento_gerir on public.taxas_estabelecimento;
create policy taxas_estabelecimento_gerir on public.taxas_estabelecimento for all to authenticated
  using (public.tem_papel(municipio_id, '{admin,coordenacao}'))
  with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));

grant select on public.cnae_perguntas to authenticated;
grant select, insert, update, delete on public.unidades_fiscais, public.taxas_estabelecimento to authenticated;
grant all on public.cnae_perguntas, public.unidades_fiscais, public.taxas_estabelecimento to service_role;
grant select on public.v_estabelecimentos, public.v_panorama to authenticated;

revoke execute on function public.competencia_cnae(uuid, text), public.valor_unidade_fiscal(uuid, int),
  public.faixa_porte(jsonb, text, numeric), public.porte_calculado(uuid, numeric, int, numeric),
  public.taxas_devidas(uuid, int), public.receita_estimada(uuid, int) from public, anon;
grant execute on function public.competencia_cnae(uuid, text), public.valor_unidade_fiscal(uuid, int),
  public.faixa_porte(jsonb, text, numeric), public.porte_calculado(uuid, numeric, int, numeric),
  public.taxas_devidas(uuid, int), public.receita_estimada(uuid, int) to authenticated, service_role;


-- ===== migrations/20261213000007_portal_fiscalizacao_cobranca.sql
-- =============================================================================
-- Portal do empresário e do cidadão, denúncias, fiscalização e cobrança
--
-- 1. Pedidos de licença (solicitacoes): pelo portal público, pelo balcão ou
--    transcritos do Empresa Fácil/REDESIM. Protocolo + código de acompanhamento.
--    Médio risco com autodeclaração recebe licença provisória automática
--    (Lei 13.874/2019, art. 3º; Resolução CGSIM nº 51/2019), se o município ativar.
--    Atividades do Anexo III da Resolução CIB/MA 88/2020: resposta positiva a uma
--    pergunta do Anexo IV torna a atividade de alto risco.
-- 2. Denúncias com protocolo, categoria, responsável, prazo e devolutiva pública.
-- 3. Fiscalização: roteiros de inspeção (checklist), autos numerados e imutáveis
--    (notificação, infração, interdição, apreensão), prazos.
-- 4. Cobrança: lançamentos das taxas por exercício, exportação em lote para o
--    sistema de arrecadação da prefeitura (SIA) e baixa pelo arquivo de retorno.
--
-- Tudo que o público faz passa por funções executadas só pelo servidor do sistema
-- (service_role): o navegador nunca escreve direto no banco.
-- =============================================================================

-- ---------------------------------------------------------------------
-- 0. Parâmetros do município e campos novos
-- ---------------------------------------------------------------------
alter table public.municipios
  add column if not exists portal_ativo boolean not null default true,
  add column if not exists provisoria_medio_risco boolean not null default true,
  add column if not exists provisoria_dias int not null default 180 check (provisoria_dias between 30 and 365),
  add column if not exists prazo_analise_dias int not null default 30 check (prazo_analise_dias between 1 and 180),
  add column if not exists prazo_denuncia_dias int not null default 30 check (prazo_denuncia_dias between 1 and 180),
  add column if not exists prazo_defesa_dias int not null default 15 check (prazo_defesa_dias between 1 and 90),
  add column if not exists contato_publico text,          -- telefone, e-mail e endereço mostrados no portal
  add column if not exists texto_autodeclaracao text,     -- null = texto padrão
  add column if not exists sistema_arrecadacao text,      -- ex.: SIA (ADTR)
  add column if not exists vencimento_dias int not null default 30 check (vencimento_dias between 1 and 365);

alter table public.estabelecimentos
  add column if not exists inscricao_municipal text;      -- inscrição no cadastro mobiliário (SIA)

alter table public.estabelecimentos drop constraint if exists estabelecimentos_origem_check;
alter table public.estabelecimentos add constraint estabelecimentos_origem_check
  check (origem in ('receita', 'planilha', 'manual', 'portal'));

alter table public.taxas
  add column if not exists codigo_receita text;           -- código do tributo no sistema de arrecadação

-- Numeração sequencial por município, série e ano (protocolos, autos, lançamentos)
create table if not exists public.numeracao (
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  serie        text not null,
  ano          int not null,
  ultimo       int not null default 0,
  primary key (municipio_id, serie, ano)
);

create or replace function public.proximo_numero(p_municipio uuid, p_serie text, p_ano int)
returns int language sql volatile security definer set search_path = public as $$
  insert into numeracao as n (municipio_id, serie, ano, ultimo) values (p_municipio, p_serie, p_ano, 1)
  on conflict (municipio_id, serie, ano) do update set ultimo = n.ultimo + 1
  returning ultimo
$$;

create or replace function public.ano_local() returns int
language sql stable as $$ select extract(year from now() at time zone 'America/Sao_Paulo')::int $$;

-- Código aleatório legível (sem 0/O, 1/I): 32 símbolos
create or replace function public.gerar_codigo(p_tam int) returns text
language sql volatile set search_path = public, extensions as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (get_byte(b, i) % 32) + 1, 1), '' order by i)
    from (select gen_random_bytes(p_tam) as b) x, generate_series(0, p_tam - 1) i
$$;

create or replace function public.hash_codigo(p text) returns text
language sql immutable set search_path = public, extensions as $$
  select encode(digest(upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g')), 'sha256'), 'hex')
$$;

-- CNPJ numérico ou alfanumérico (IN RFB 2.229/2024): 12 posições [0-9A-Z] + 2 dígitos verificadores.
-- Valor de cada posição = código ASCII − 48.
create or replace function public.cnpj_valido(p text) returns boolean
language plpgsql immutable as $$
declare
  w1 int[] := '{5,4,3,2,9,8,7,6,5,4,3,2}';
  w2 int[] := '{6,5,4,3,2,9,8,7,6,5,4,3,2}';
  s int; r int; i int;
begin
  if p is null or p !~ '^[0-9A-Z]{12}[0-9]{2}$' or p ~ '^(.)\1{13}$' then return false; end if;
  s := 0;
  for i in 1..12 loop s := s + (ascii(substr(p, i, 1)) - 48) * w1[i]; end loop;
  r := s % 11; r := case when r < 2 then 0 else 11 - r end;
  if r <> substr(p, 13, 1)::int then return false; end if;
  s := 0;
  for i in 1..13 loop s := s + (ascii(substr(p, i, 1)) - 48) * w2[i]; end loop;
  r := s % 11; r := case when r < 2 then 0 else 11 - r end;
  return r = substr(p, 14, 1)::int;
end $$;

create or replace function public.normalizar_cnpj(p text) returns text
language sql immutable as $$ select upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g')) $$;

-- ---------------------------------------------------------------------
-- 1. Pedidos de licença
-- ---------------------------------------------------------------------
create table if not exists public.solicitacoes (
  id                 uuid primary key default gen_random_uuid(),
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  protocolo_ano      int not null,
  protocolo_numero   int not null,
  protocolo          text not null,
  token_hash         text,
  origem             text not null default 'portal' check (origem in ('portal', 'balcao', 'redesim')),
  protocolo_externo  text,                       -- nº do processo no Empresa Fácil/REDESIM
  tipo               text not null check (tipo in ('inicial', 'renovacao', 'alteracao')),
  estabelecimento_id uuid references public.estabelecimentos(id) on delete set null,
  cnpj               char(14) not null,
  razao_social       text not null,
  nome_fantasia      text,
  cnae_principal     char(7) not null references public.cnaes(codigo),
  cnaes_secundarios  char(7)[] not null default '{}',
  logradouro         text,
  numero             text,
  complemento        text,
  bairro             text,
  cep                char(8),
  telefone           text,
  email              text,
  area_m2            numeric(10,2) check (area_m2 >= 0),
  empregados         int check (empregados >= 0),
  solicitante_nome   text not null,
  solicitante_cpf    char(11),
  solicitante_email  text,
  solicitante_telefone text,
  rt_nome            text,                       -- responsável técnico
  rt_conselho        text,
  rt_registro        text,
  respostas          jsonb not null default '{}'::jsonb,   -- {"12": true, "13": false}
  risco              public.risco not null,
  competencia        text not null default 'municipio',
  autodeclaracao     boolean not null default false,
  declaracao_texto   text,
  declarada_em       timestamptz,
  situacao           text not null default 'recebida'
                     check (situacao in ('recebida', 'em_analise', 'pendente', 'vistoria', 'deferida', 'indeferida', 'cancelada')),
  prazo              date,                       -- da análise, ou do requerente quando pendente
  provisoria_ate     date,                       -- licença provisória (médio risco + autodeclaração)
  codigo_verificacao text unique,                -- verificação pública da licença provisória
  exigencia          text,                       -- o que falta (o requerente vê)
  parecer            text,                       -- decisão final (o requerente vê)
  licenca_id         uuid references public.licencas(id),
  analista_id        uuid references auth.users(id),
  registrada_por     uuid references auth.users(id),
  recebida_em        timestamptz not null default now(),
  atualizada_em      timestamptz not null default now(),
  concluida_em       timestamptz,
  unique (municipio_id, protocolo_ano, protocolo_numero),
  unique (municipio_id, protocolo)
);
create index if not exists solicitacoes_situacao_idx on public.solicitacoes (municipio_id, situacao, recebida_em desc);
create index if not exists solicitacoes_estab_idx on public.solicitacoes (estabelecimento_id);

-- Documentos que o município exige no pedido
create table if not exists public.documentos_exigidos (
  id           uuid primary key default gen_random_uuid(),
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  codigo       text not null,
  descricao    text not null,
  ajuda        text,
  riscos       public.risco[] not null default '{medio,alto}',
  tipos        text[] not null default '{inicial,renovacao,alteracao}',
  cnaes        text[] not null default '{}',     -- prefixos; vazio = todas as atividades
  obrigatorio  boolean not null default true,
  ordem        int not null default 0,
  ativo        boolean not null default true,
  unique (municipio_id, codigo)
);

create or replace function public.semear_documentos_exigidos(p_municipio uuid) returns void
language sql security definer set search_path = public as $$
  insert into documentos_exigidos (municipio_id, codigo, descricao, ajuda, riscos, tipos, cnaes, obrigatorio, ordem) values
    (p_municipio, 'ato_constitutivo', 'Contrato social, requerimento de empresário ou certificado do MEI',
     'Documento que comprova a constituição da empresa e as atividades exercidas.', '{medio,alto}', '{inicial,alteracao}', '{}', true, 10),
    (p_municipio, 'doc_responsavel', 'Documento de identidade com CPF do responsável legal',
     null, '{medio,alto}', '{inicial,renovacao,alteracao}', '{}', true, 20),
    (p_municipio, 'controle_pragas', 'Certificado de controle de vetores e pragas urbanas (dedetização)',
     'Emitido por empresa especializada licenciada, dentro da validade.', '{medio,alto}', '{inicial,renovacao,alteracao}', '{}', true, 30),
    (p_municipio, 'caixa_dagua', 'Comprovante de higienização do reservatório de água',
     'Feita nos últimos 6 meses.', '{medio,alto}', '{inicial,renovacao,alteracao}', '{}', true, 40),
    (p_municipio, 'boas_praticas', 'Manual de Boas Práticas e Procedimentos Operacionais Padronizados (POPs)',
     'Exigido de quem fabrica, manipula, fraciona ou serve alimentos (RDC Anvisa nº 216/2004).', '{medio,alto}',
     '{inicial,renovacao,alteracao}', '{10,11,1091,4721,4722,4729,5611,5612,5620}', true, 50),
    (p_municipio, 'pgrss', 'Plano de Gerenciamento de Resíduos de Serviços de Saúde (PGRSS)',
     'RDC Anvisa nº 222/2018.', '{medio,alto}', '{inicial,renovacao,alteracao}', '{86,75,8711,8712,9602}', true, 60),
    (p_municipio, 'responsavel_tecnico', 'Certidão de regularidade do responsável técnico no conselho de classe',
     'Quando a atividade exige responsável técnico.', '{alto}', '{inicial,renovacao,alteracao}', '{}', false, 70),
    (p_municipio, 'alvara_anterior', 'Alvará sanitário anterior',
     null, '{medio,alto}', '{renovacao}', '{}', false, 80),
    (p_municipio, 'outros', 'Outros documentos', 'Fotos do local, laudos ou o que mais ajudar na análise.',
     '{medio,alto}', '{inicial,renovacao,alteracao}', '{}', false, 99)
  on conflict (municipio_id, codigo) do nothing
$$;

select public.semear_documentos_exigidos(id) from public.municipios;

create or replace function public.municipio_novo_documentos() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform semear_documentos_exigidos(new.id);
  return new;
end $$;
drop trigger if exists municipios_documentos on public.municipios;
create trigger municipios_documentos after insert on public.municipios
  for each row execute function public.municipio_novo_documentos();

-- ---------------------------------------------------------------------
-- 2. Denúncias (a tabela já existia: ganha protocolo e tramitação)
-- ---------------------------------------------------------------------
alter table public.denuncias
  add column if not exists protocolo_ano    int,
  add column if not exists protocolo_numero int,
  add column if not exists protocolo        text,
  add column if not exists token_hash       text,
  add column if not exists origem           text not null default 'balcao',
  add column if not exists categoria        text not null default 'outros',
  add column if not exists estabelecimento_informado text,
  add column if not exists bairro           text,
  add column if not exists anonima          boolean not null default true,
  add column if not exists denunciante_nome text,
  add column if not exists denunciante_contato text,
  add column if not exists responsavel_id   uuid references auth.users(id),
  add column if not exists prazo            date,
  add column if not exists resposta         text,             -- devolutiva ao denunciante
  add column if not exists concluida_em     timestamptz,
  add column if not exists inspecao_id      uuid references public.inspecoes(id) on delete set null,
  add column if not exists registrada_por   uuid references auth.users(id);

alter table public.denuncias drop constraint if exists denuncias_situacao_check;
alter table public.denuncias add constraint denuncias_situacao_check
  check (situacao in ('aberta', 'apurando', 'procedente', 'improcedente', 'arquivada'));
alter table public.denuncias drop constraint if exists denuncias_origem_check;
alter table public.denuncias add constraint denuncias_origem_check
  check (origem in ('portal', 'balcao', 'telefone', 'ouvidoria', 'oficio'));
alter table public.denuncias drop constraint if exists denuncias_categoria_check;
alter table public.denuncias add constraint denuncias_categoria_check
  check (categoria in ('alimentos', 'higiene', 'agua', 'saude', 'medicamentos', 'vetores', 'residuos', 'outros'));

-- protocolo para as denúncias que já existiam
do $$
declare d record; n int;
begin
  for d in select id, municipio_id, extract(year from recebida_em at time zone 'America/Sao_Paulo')::int as ano
             from public.denuncias where protocolo is null order by recebida_em loop
    n := public.proximo_numero(d.municipio_id, 'denuncia', d.ano);
    update public.denuncias set protocolo_ano = d.ano, protocolo_numero = n,
           protocolo = 'D-' || d.ano || '-' || lpad(n::text, 5, '0')
     where id = d.id;
  end loop;
end $$;

create unique index if not exists denuncias_protocolo_idx on public.denuncias (municipio_id, protocolo);
create index if not exists denuncias_situacao_idx on public.denuncias (municipio_id, situacao, recebida_em desc);

-- Andamentos (histórico) de pedidos e denúncias. publico = o requerente/denunciante vê.
create table if not exists public.andamentos (
  id             uuid primary key default gen_random_uuid(),
  municipio_id   uuid not null references public.municipios(id) on delete cascade,
  solicitacao_id uuid references public.solicitacoes(id) on delete cascade,
  denuncia_id    uuid references public.denuncias(id) on delete cascade,
  quando         timestamptz not null default now(),
  autor_id       uuid references auth.users(id),    -- null = requerente ou sistema
  texto          text not null,
  publico        boolean not null default true,
  check ((solicitacao_id is null) <> (denuncia_id is null))
);
create index if not exists andamentos_solic_idx on public.andamentos (solicitacao_id, quando);
create index if not exists andamentos_den_idx on public.andamentos (denuncia_id, quando);

-- Anexos (documentos do pedido, fotos da denúncia) no armazenamento privado "documentos"
create table if not exists public.anexos (
  id             uuid primary key default gen_random_uuid(),
  municipio_id   uuid not null references public.municipios(id) on delete cascade,
  solicitacao_id uuid references public.solicitacoes(id) on delete cascade,
  denuncia_id    uuid references public.denuncias(id) on delete cascade,
  tipo           text not null default 'outros',
  nome           text not null,
  caminho        text not null unique,
  tamanho        int,
  mime           text,
  enviado_em     timestamptz not null default now(),
  enviado_por    uuid references auth.users(id),    -- null = requerente pelo portal
  check ((solicitacao_id is null) <> (denuncia_id is null))
);

insert into storage.buckets (id, name, public) values ('documentos', 'documentos', false)
on conflict do nothing;

-- ---------------------------------------------------------------------
-- 3. Numeração de protocolos
-- ---------------------------------------------------------------------
create or replace function public.numerar_protocolo() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_serie text := case tg_table_name when 'solicitacoes' then 'solicitacao' else 'denuncia' end;
        v_pref text := case tg_table_name when 'solicitacoes' then 'P' else 'D' end;
begin
  if new.protocolo is null then
    new.protocolo_ano := ano_local();
    new.protocolo_numero := proximo_numero(new.municipio_id, v_serie, new.protocolo_ano);
    new.protocolo := v_pref || '-' || new.protocolo_ano || '-' || lpad(new.protocolo_numero::text, 5, '0');
  end if;
  return new;
end $$;

drop trigger if exists solicitacoes_protocolo on public.solicitacoes;
create trigger solicitacoes_protocolo before insert on public.solicitacoes
  for each row execute function public.numerar_protocolo();
drop trigger if exists denuncias_protocolo on public.denuncias;
create trigger denuncias_protocolo before insert on public.denuncias
  for each row execute function public.numerar_protocolo();

create or replace function public.tocar_solicitacao() returns trigger
language plpgsql as $$ begin new.atualizada_em := now(); return new; end $$;
drop trigger if exists solicitacoes_tocar on public.solicitacoes;
create trigger solicitacoes_tocar before update on public.solicitacoes
  for each row execute function public.tocar_solicitacao();

-- ---------------------------------------------------------------------
-- 4. Atividades: risco, competência, perguntas e documentos de um pedido
-- ---------------------------------------------------------------------
create or replace function public.analisar_atividades(p_municipio uuid, p_cnaes text[])
returns table (codigo text, descricao text, risco public.risco, competencia text, anexo text, perguntas int[])
language sql stable security definer set search_path = public as $$
  select c.codigo::text, c.descricao, risco_cnae(p_municipio, c.codigo), competencia_cnae(p_municipio, c.codigo),
         r.anexo,
         -- ajuste do município prevalece: aí as perguntas não se aplicam
         case when exists (select 1 from cnae_risco_municipio x where x.municipio_id = p_municipio and x.cnae = c.codigo)
              then null else r.perguntas end
    from unnest(p_cnaes) with ordinality as u(cod, ord)
    join cnaes c on c.codigo = u.cod
    left join lateral (select anexo, perguntas from cnae_risco where c.codigo like prefixo || '%'
                        order by length(prefixo) desc limit 1) r on true
   order by u.ord
$$;

-- risco de uma atividade com as respostas do Anexo IV
create or replace function public.risco_com_respostas(p_municipio uuid, p_cnae text, p_respostas jsonb)
returns public.risco language plpgsql stable security definer set search_path = public as $$
declare a record; q int;
begin
  select * into a from analisar_atividades(p_municipio, array[p_cnae]);
  if not found then return 'nao_sujeito'; end if;
  if a.risco = 'medio' and a.perguntas is not null then
    foreach q in array a.perguntas loop
      if coalesce((p_respostas ->> q::text)::boolean, false) then return 'alto'; end if;
    end loop;
  end if;
  return a.risco;
end $$;

create or replace function public.documentos_requeridos(p_municipio uuid, p_cnaes text[], p_risco public.risco, p_tipo text)
returns table (codigo text, descricao text, ajuda text, obrigatorio boolean)
language sql stable security definer set search_path = public as $$
  select d.codigo, d.descricao, d.ajuda, d.obrigatorio
    from documentos_exigidos d
   where d.municipio_id = p_municipio and d.ativo
     and p_risco = any(d.riscos) and p_tipo = any(d.tipos)
     and (d.cnaes = '{}' or exists (select 1 from unnest(d.cnaes) pf, unnest(p_cnaes) c where c like pf || '%'))
   order by d.ordem, d.descricao
$$;

-- ---------------------------------------------------------------------
-- 5. Criação de pedido (portal, balcão ou REDESIM)
-- ---------------------------------------------------------------------
create or replace function public.texto_autodeclaracao_padrao() returns text
language sql immutable as $$
  select 'Declaro, sob as penas da lei, que as informações prestadas neste pedido são verdadeiras; que o '
      || 'estabelecimento cumpre as normas sanitárias aplicáveis às atividades exercidas; e que estou ciente de '
      || 'que a licença concedida com base nesta declaração pode ser revista ou cancelada a qualquer tempo, se a '
      || 'fiscalização constatar que as condições declaradas não correspondem à realidade, sem prejuízo das '
      || 'penalidades previstas na legislação sanitária e no art. 299 do Código Penal '
      || '(Lei nº 13.874/2019, art. 3º; Resolução CGSIM nº 51/2019).'
$$;

create or replace function public._criar_solicitacao(p_municipio uuid, p jsonb, p_origem text, p_autor uuid)
returns table (id uuid, protocolo text, token text, situacao text, risco public.risco, provisoria_ate date,
               codigo_verificacao text, estabelecimento_id uuid)
language plpgsql security definer set search_path = public, extensions as $$
#variable_conflict use_column
declare
  m        municipios;
  v_cnpj   text := normalizar_cnpj(p->>'cnpj');
  v_princ  text := regexp_replace(coalesce(p->>'cnae_principal', ''), '\D', '', 'g');
  v_sec    text[];
  v_resp   jsonb := coalesce(p->'respostas', '{}'::jsonb);
  c        text;
  x        risco;
  v_risco  risco := 'nao_sujeito';
  n_mun    int := 0;
  n_est    int := 0;
  p_est    boolean := false;
  v_comp   text;
  v_est    uuid;
  e        estabelecimentos;
  v_tipo   text;
  v_token  text;
  v_aberta text;
  v_decl   boolean := coalesce((p->>'autodeclaracao')::boolean, false);
  v_prov   date;
  v_cod    text;
  v_area   numeric := nullif(regexp_replace(coalesce(p->>'area_m2', ''), '[^0-9.]', '', 'g'), '')::numeric;
  v_empr   int := nullif(regexp_replace(coalesce(p->>'empregados', ''), '\D', '', 'g'), '')::int;
  v_cep    text := nullif(regexp_replace(coalesce(p->>'cep', ''), '\D', '', 'g'), '');
  v_cpf    text := nullif(regexp_replace(coalesce(p->>'solicitante_cpf', ''), '\D', '', 'g'), '');
  s        solicitacoes;
begin
  select * into m from municipios where municipios.id = p_municipio and ativo;
  if not found then raise exception 'Município não encontrado.'; end if;
  if not cnpj_valido(v_cnpj) then raise exception 'CNPJ inválido. Confira os números digitados.'; end if;
  if length(trim(coalesce(p->>'razao_social', ''))) < 3 then raise exception 'Informe a razão social da empresa.'; end if;
  if length(trim(coalesce(p->>'solicitante_nome', ''))) < 3 then raise exception 'Informe o nome de quem faz o pedido.'; end if;
  if coalesce(p->>'solicitante_email', '') = '' and coalesce(p->>'solicitante_telefone', '') = '' then
    raise exception 'Informe um e-mail ou telefone para contato.';
  end if;
  if not exists (select 1 from cnaes where codigo = v_princ) then
    raise exception 'Atividade principal (CNAE) não encontrada na tabela oficial.';
  end if;
  if v_cep is not null and length(v_cep) <> 8 then v_cep := null; end if;
  if v_cpf is not null and length(v_cpf) <> 11 then raise exception 'CPF do solicitante inválido.'; end if;

  select coalesce(array_agg(distinct d), '{}') into v_sec
    from (select regexp_replace(t, '\D', '', 'g') as d
            from jsonb_array_elements_text(coalesce(p->'cnaes_secundarios', '[]'::jsonb)) t) z
   where d <> v_princ and exists (select 1 from cnaes where codigo = d);

  -- risco e competência (mesma regra de calcular_risco_estabelecimento)
  foreach c in array (array[v_princ] || v_sec) loop
    x := risco_com_respostas(p_municipio, c, v_resp);
    if risco_ordem(x) > risco_ordem(v_risco) then v_risco := x; end if;
    if x <> 'nao_sujeito' then
      if competencia_cnae(p_municipio, c) = 'estado' then
        n_est := n_est + 1;
        if c = v_princ then p_est := true; end if;
      else
        n_mun := n_mun + 1;
      end if;
    end if;
  end loop;
  v_comp := case when p_est or (n_est > 0 and n_mun = 0) then 'estado' else 'municipio' end;

  if v_risco in ('nao_sujeito', 'baixo') then
    raise exception 'As atividades informadas são de baixo risco ou não sujeitas à vigilância sanitária: estão dispensadas de licença sanitária (Lei nº 13.874/2019).';
  end if;
  if v_comp = 'estado' then
    raise exception 'A atividade é de competência estadual: a licença é emitida pela SUVISA/SES-MA, pelo portal Empresa Fácil.';
  end if;
  if p_origem = 'portal' and not v_decl then
    raise exception 'Para enviar o pedido é preciso aceitar a declaração de responsabilidade.';
  end if;

  -- estabelecimento: o do cadastro ou um novo
  select * into e from estabelecimentos where municipio_id = p_municipio and cnpj = v_cnpj;
  if found then
    v_est := e.id;
    -- respostas do Anexo IV elevam o risco: a classificação passa a ser a declarada
    if v_risco = 'alto' and e.risco = 'medio' and not e.risco_manual then
      update estabelecimentos set risco = 'alto', risco_manual = true where estabelecimentos.id = v_est;
    end if;
  else
    insert into estabelecimentos (municipio_id, cnpj, razao_social, nome_fantasia, cnae_principal, cnaes_secundarios,
                                  logradouro, numero, complemento, bairro, cep, telefone, email, area_m2, empregados,
                                  origem, risco, risco_manual)
    values (p_municipio, v_cnpj, trim(p->>'razao_social'), nullif(trim(p->>'nome_fantasia'), ''), v_princ, v_sec,
            nullif(trim(p->>'logradouro'), ''), nullif(trim(p->>'numero'), ''), nullif(trim(p->>'complemento'), ''),
            nullif(trim(p->>'bairro'), ''), v_cep, nullif(trim(p->>'telefone'), ''), nullif(trim(p->>'email'), ''),
            v_area, v_empr, case when p_origem = 'portal' then 'portal' else 'manual' end,
            v_risco, v_risco = 'alto' and exists (select 1 from analisar_atividades(p_municipio, array[v_princ] || v_sec) a
                                                   where a.risco = 'medio' and a.perguntas is not null))
    returning estabelecimentos.id into v_est;
  end if;

  select s2.protocolo into v_aberta from solicitacoes s2
   where s2.estabelecimento_id = v_est and s2.situacao in ('recebida', 'em_analise', 'pendente', 'vistoria') limit 1;
  if v_aberta is not null then
    raise exception 'Já existe um pedido em andamento para este CNPJ (protocolo %). Acompanhe o andamento por ele.', v_aberta;
  end if;

  v_tipo := coalesce(nullif(p->>'tipo', ''),
                     case when exists (select 1 from licencas l where l.estabelecimento_id = v_est) then 'renovacao' else 'inicial' end);
  if v_tipo not in ('inicial', 'renovacao', 'alteracao') then raise exception 'Tipo de pedido inválido.'; end if;

  -- licença provisória: médio risco, autodeclaração aceita e sem alvará vigente
  if m.provisoria_medio_risco and v_risco = 'medio' and v_decl
     and not exists (select 1 from licencas l where l.estabelecimento_id = v_est and l.situacao = 'vigente'
                                                and l.valida_ate >= current_date) then
    v_prov := current_date + m.provisoria_dias;
    v_cod := 'PV-' || gerar_codigo(4) || '-' || gerar_codigo(4);
  end if;

  v_token := gerar_codigo(4) || '-' || gerar_codigo(4);

  insert into solicitacoes (municipio_id, token_hash, origem, protocolo_externo, tipo, estabelecimento_id, cnpj,
      razao_social, nome_fantasia, cnae_principal, cnaes_secundarios, logradouro, numero, complemento, bairro, cep,
      telefone, email, area_m2, empregados, solicitante_nome, solicitante_cpf, solicitante_email, solicitante_telefone,
      rt_nome, rt_conselho, rt_registro, respostas, risco, competencia, autodeclaracao, declaracao_texto, declarada_em,
      prazo, provisoria_ate, codigo_verificacao, registrada_por)
  values (p_municipio, hash_codigo(v_token), p_origem, nullif(trim(p->>'protocolo_externo'), ''), v_tipo, v_est, v_cnpj,
      trim(p->>'razao_social'), nullif(trim(p->>'nome_fantasia'), ''), v_princ, v_sec,
      nullif(trim(p->>'logradouro'), ''), nullif(trim(p->>'numero'), ''), nullif(trim(p->>'complemento'), ''),
      nullif(trim(p->>'bairro'), ''), v_cep, nullif(trim(p->>'telefone'), ''), nullif(trim(p->>'email'), ''),
      v_area, v_empr, trim(p->>'solicitante_nome'), v_cpf, nullif(trim(p->>'solicitante_email'), ''),
      nullif(trim(p->>'solicitante_telefone'), ''), nullif(trim(p->>'rt_nome'), ''), nullif(trim(p->>'rt_conselho'), ''),
      nullif(trim(p->>'rt_registro'), ''), v_resp, v_risco, v_comp, v_decl,
      case when v_decl then coalesce(m.texto_autodeclaracao, texto_autodeclaracao_padrao()) end,
      case when v_decl then now() end,
      current_date + m.prazo_analise_dias, v_prov, v_cod, p_autor)
  returning * into s;

  insert into andamentos (municipio_id, solicitacao_id, autor_id, texto) values
    (p_municipio, s.id, p_autor,
     case p_origem when 'portal' then 'Pedido recebido pelo portal.'
                   when 'redesim' then 'Pedido recebido pelo Empresa Fácil/REDESIM' || coalesce(' (processo ' || s.protocolo_externo || ')', '') || '.'
                   else 'Pedido registrado no atendimento da Vigilância Sanitária.' end);
  if v_prov is not null then
    insert into andamentos (municipio_id, solicitacao_id, texto) values
      (p_municipio, s.id, 'Licença provisória concedida pela autodeclaração (atividade de médio risco), válida até '
                          || to_char(v_prov, 'DD/MM/YYYY') || ' ou até a decisão final do pedido.');
  end if;

  return query select s.id, s.protocolo, v_token, s.situacao, s.risco, s.provisoria_ate, s.codigo_verificacao, v_est;
end $$;

-- Portal (chamado pelo servidor do sistema com a chave de serviço)
create or replace function public.portal_solicitar(p_municipio uuid, p jsonb)
returns table (id uuid, protocolo text, token text, situacao text, risco public.risco, provisoria_ate date,
               codigo_verificacao text, estabelecimento_id uuid)
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from municipios where municipios.id = p_municipio and ativo and portal_ativo) then
    raise exception 'O portal deste município não está disponível.';
  end if;
  return query select * from _criar_solicitacao(p_municipio, p, 'portal', null);
end $$;

-- Atendimento (servidor logado): balcão ou transcrição do Empresa Fácil/REDESIM
create or replace function public.registrar_solicitacao(p_municipio uuid, p jsonb)
returns table (id uuid, protocolo text, token text, situacao text, risco public.risco, provisoria_ate date,
               codigo_verificacao text, estabelecimento_id uuid)
language plpgsql security definer set search_path = public as $$
declare v_origem text := coalesce(nullif(p->>'origem', ''), 'balcao');
begin
  if not tem_papel(p_municipio, '{admin,coordenacao,fiscal,atendimento}') then
    raise exception 'Sem permissão para registrar pedidos neste município.';
  end if;
  if v_origem not in ('balcao', 'redesim') then raise exception 'Origem inválida.'; end if;
  return query select * from _criar_solicitacao(p_municipio, p, v_origem, auth.uid());
end $$;

-- ---------------------------------------------------------------------
-- 6. Tramitação do pedido pela equipe
-- ---------------------------------------------------------------------
create or replace function public.tramitar_solicitacao(p_id uuid, p_acao text, p_texto text default null, p_prazo date default null)
returns text language plpgsql security definer set search_path = public as $$
declare s solicitacoes; v_texto text := nullif(trim(coalesce(p_texto, '')), '');
begin
  select * into s from solicitacoes where id = p_id for update;
  if not found or not tem_papel(s.municipio_id, '{admin,coordenacao,fiscal,atendimento}') then
    raise exception 'Pedido não encontrado.';
  end if;
  if p_acao <> 'nota' and s.situacao not in ('recebida', 'em_analise', 'pendente', 'vistoria')
     and not (p_acao = 'revogar_provisoria') then
    raise exception 'Este pedido já foi concluído.';
  end if;
  if p_acao in ('indeferir', 'revogar_provisoria', 'cancelar') and not tem_papel(s.municipio_id, '{admin,coordenacao}') then
    raise exception 'Só a coordenação pode %.', case p_acao when 'indeferir' then 'indeferir pedidos'
                                                           when 'cancelar' then 'cancelar pedidos'
                                                           else 'revogar licença provisória' end;
  end if;
  if p_acao in ('exigir', 'indeferir', 'cancelar', 'nota', 'revogar_provisoria') and v_texto is null then
    raise exception 'Escreva o texto da %.', case p_acao when 'exigir' then 'exigência' when 'nota' then 'anotação'
                                                         else 'justificativa' end;
  end if;

  case p_acao
    when 'assumir' then
      update solicitacoes set situacao = 'em_analise', analista_id = auth.uid() where id = p_id;
      insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
        values (s.municipio_id, p_id, auth.uid(), 'Pedido em análise pela Vigilância Sanitária.');
    when 'exigir' then
      update solicitacoes set situacao = 'pendente', exigencia = v_texto,
             prazo = coalesce(p_prazo, current_date + 30), analista_id = coalesce(analista_id, auth.uid())
       where id = p_id;
      insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
        values (s.municipio_id, p_id, auth.uid(), 'Complementação solicitada: ' || v_texto);
    when 'vistoria' then
      update solicitacoes set situacao = 'vistoria', prazo = coalesce(p_prazo, prazo),
             analista_id = coalesce(analista_id, auth.uid())
       where id = p_id;
      insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
        values (s.municipio_id, p_id, auth.uid(), 'Encaminhado para vistoria no local' ||
                coalesce(' (prevista até ' || to_char(p_prazo, 'DD/MM/YYYY') || ')', '') || '.');
    when 'indeferir' then
      update solicitacoes set situacao = 'indeferida', parecer = v_texto, concluida_em = now() where id = p_id;
      insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
        values (s.municipio_id, p_id, auth.uid(), 'Pedido indeferido: ' || v_texto);
    when 'cancelar' then
      update solicitacoes set situacao = 'cancelada', parecer = v_texto, concluida_em = now() where id = p_id;
      insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
        values (s.municipio_id, p_id, auth.uid(), 'Pedido cancelado: ' || v_texto);
    when 'revogar_provisoria' then
      if s.provisoria_ate is null or s.provisoria_ate < current_date then
        raise exception 'Este pedido não tem licença provisória vigente.';
      end if;
      update solicitacoes set provisoria_ate = current_date - 1 where id = p_id;
      insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
        values (s.municipio_id, p_id, auth.uid(), 'Licença provisória revogada: ' || v_texto);
    when 'nota' then
      insert into andamentos (municipio_id, solicitacao_id, autor_id, texto, publico)
        values (s.municipio_id, p_id, auth.uid(), v_texto, false);
    else
      raise exception 'Ação desconhecida.';
  end case;
  return (select situacao from solicitacoes where id = p_id);
end $$;

-- Deferimento: chamado logo depois de emitir o alvará do pedido
create or replace function public.deferir_solicitacao(p_id uuid, p_licenca uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s solicitacoes; l licencas;
begin
  select * into s from solicitacoes where id = p_id for update;
  if not found or not tem_papel(s.municipio_id, '{admin,coordenacao}') then raise exception 'Pedido não encontrado.'; end if;
  select * into l from licencas where id = p_licenca;
  if not found or l.estabelecimento_id is distinct from s.estabelecimento_id then
    raise exception 'O alvará não é do estabelecimento deste pedido.';
  end if;
  if s.situacao not in ('recebida', 'em_analise', 'pendente', 'vistoria') then raise exception 'Este pedido já foi concluído.'; end if;
  update solicitacoes set situacao = 'deferida', licenca_id = p_licenca, concluida_em = now(), exigencia = null,
         parecer = 'Alvará sanitário nº ' || lpad(l.numero::text, 4, '0') || '/' || l.ano || ' emitido, válido até '
                   || to_char(l.valida_ate, 'DD/MM/YYYY') || '.'
   where id = p_id;
  -- dados declarados completam o cadastro (sem sobrescrever o que a equipe já informou)
  update estabelecimentos set area_m2 = coalesce(area_m2, s.area_m2), empregados = coalesce(empregados, s.empregados)
   where id = s.estabelecimento_id;
  insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
    values (s.municipio_id, p_id, auth.uid(), 'Pedido deferido. Alvará sanitário nº ' || lpad(l.numero::text, 4, '0') || '/'
            || l.ano || ' emitido, válido até ' || to_char(l.valida_ate, 'DD/MM/YYYY') || '.');
end $$;

-- ---------------------------------------------------------------------
-- 7. Denúncias: criação e tramitação
-- ---------------------------------------------------------------------
create or replace function public._criar_denuncia(p_municipio uuid, p jsonb, p_origem text, p_autor uuid)
returns table (id uuid, protocolo text, token text)
language plpgsql security definer set search_path = public, extensions as $$
#variable_conflict use_column
declare
  m       municipios;
  v_desc  text := trim(coalesce(p->>'descricao', ''));
  v_cat   text := coalesce(nullif(p->>'categoria', ''), 'outros');
  v_cnpj  text := normalizar_cnpj(p->>'cnpj');
  v_est   uuid;
  v_anon  boolean := coalesce((p->>'anonima')::boolean, true);
  v_token text := gerar_codigo(4) || '-' || gerar_codigo(4);
  d       denuncias;
begin
  select * into m from municipios where municipios.id = p_municipio and ativo;
  if not found then raise exception 'Município não encontrado.'; end if;
  if length(v_desc) < 15 then raise exception 'Descreva o problema com um pouco mais de detalhe.'; end if;
  if length(v_desc) > 4000 then raise exception 'A descrição passou do limite de 4.000 caracteres.'; end if;
  if v_cat not in ('alimentos', 'higiene', 'agua', 'saude', 'medicamentos', 'vetores', 'residuos', 'outros') then
    v_cat := 'outros';
  end if;
  if length(coalesce(p->>'local', '')) + length(coalesce(p->>'estabelecimento', '')) + length(v_cnpj) < 3 then
    raise exception 'Informe onde fica o problema (nome do estabelecimento ou endereço).';
  end if;
  if p->>'estabelecimento_id' is not null then
    select e.id into v_est from estabelecimentos e where e.id = (p->>'estabelecimento_id')::uuid and e.municipio_id = p_municipio;
  elsif cnpj_valido(v_cnpj) then
    select e.id into v_est from estabelecimentos e where e.municipio_id = p_municipio and e.cnpj = v_cnpj;
  end if;

  insert into denuncias (municipio_id, estabelecimento_id, descricao, local_informado, token_hash, origem, categoria,
                         estabelecimento_informado, bairro, anonima, denunciante_nome, denunciante_contato, prazo, registrada_por)
  values (p_municipio, v_est, v_desc, nullif(trim(p->>'local'), ''), hash_codigo(v_token), p_origem, v_cat,
          nullif(trim(p->>'estabelecimento'), ''), nullif(trim(p->>'bairro'), ''), v_anon,
          case when v_anon then null else nullif(trim(p->>'nome'), '') end,
          case when v_anon then null else nullif(trim(p->>'contato'), '') end,
          current_date + m.prazo_denuncia_dias, p_autor)
  returning * into d;

  insert into andamentos (municipio_id, denuncia_id, autor_id, texto)
    values (p_municipio, d.id, p_autor, case p_origem when 'portal' then 'Denúncia recebida pelo portal.'
                                                      else 'Denúncia registrada pela Vigilância Sanitária.' end);
  return query select d.id, d.protocolo, v_token;
end $$;

create or replace function public.portal_denunciar(p_municipio uuid, p jsonb)
returns table (id uuid, protocolo text, token text)
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from municipios where municipios.id = p_municipio and ativo and portal_ativo) then
    raise exception 'O portal deste município não está disponível.';
  end if;
  return query select * from _criar_denuncia(p_municipio, p - 'estabelecimento_id', 'portal', null);
end $$;

create or replace function public.registrar_denuncia(p_municipio uuid, p jsonb)
returns table (id uuid, protocolo text, token text)
language plpgsql security definer set search_path = public as $$
declare v_origem text := coalesce(nullif(p->>'origem', ''), 'balcao');
begin
  if not tem_papel(p_municipio, '{admin,coordenacao,fiscal,atendimento}') then
    raise exception 'Sem permissão para registrar denúncias neste município.';
  end if;
  if v_origem not in ('balcao', 'telefone', 'ouvidoria', 'oficio') then raise exception 'Origem inválida.'; end if;
  return query select * from _criar_denuncia(p_municipio, p, v_origem, auth.uid());
end $$;

create or replace function public.tramitar_denuncia(p_id uuid, p_acao text, p_texto text default null, p_dados jsonb default '{}'::jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare d denuncias; v_texto text := nullif(trim(coalesce(p_texto, '')), ''); v_uid uuid; v_nome text; v_sit text;
begin
  select * into d from denuncias where id = p_id for update;
  if not found or not tem_papel(d.municipio_id, '{admin,coordenacao,fiscal,atendimento}') then
    raise exception 'Denúncia não encontrada.';
  end if;
  if p_acao not in ('nota', 'vincular') and not tem_papel(d.municipio_id, '{admin,coordenacao,fiscal}') then
    raise exception 'Seu perfil só pode anotar e vincular denúncias.';
  end if;
  if p_acao in ('atribuir', 'prazo', 'concluir') and d.situacao not in ('aberta', 'apurando') then
    raise exception 'Esta denúncia já foi concluída.';
  end if;

  case p_acao
    when 'atribuir' then
      v_uid := nullif(p_dados->>'responsavel', '')::uuid;
      select nome into v_nome from membros where user_id = v_uid and municipio_id = d.municipio_id and ativo;
      if v_nome is null then raise exception 'Escolha um servidor da equipe.'; end if;
      update denuncias set responsavel_id = v_uid, situacao = 'apurando' where id = p_id;
      insert into andamentos (municipio_id, denuncia_id, autor_id, texto, publico)
        values (d.municipio_id, p_id, auth.uid(), 'Encaminhada para apuração por ' || v_nome || '.', false);
      insert into andamentos (municipio_id, denuncia_id, autor_id, texto)
        values (d.municipio_id, p_id, auth.uid(), 'Denúncia em apuração pela Vigilância Sanitária.');
    when 'prazo' then
      update denuncias set prazo = (p_dados->>'prazo')::date where id = p_id;
      insert into andamentos (municipio_id, denuncia_id, autor_id, texto, publico)
        values (d.municipio_id, p_id, auth.uid(), 'Prazo de apuração alterado para '
                || to_char((p_dados->>'prazo')::date, 'DD/MM/YYYY') || '.', false);
    when 'vincular' then
      if not exists (select 1 from estabelecimentos where id = (p_dados->>'estabelecimento')::uuid
                                                        and municipio_id = d.municipio_id) then
        raise exception 'Estabelecimento não encontrado.';
      end if;
      update denuncias set estabelecimento_id = (p_dados->>'estabelecimento')::uuid where id = p_id;
      insert into andamentos (municipio_id, denuncia_id, autor_id, texto, publico)
        values (d.municipio_id, p_id, auth.uid(), 'Denúncia vinculada ao cadastro do estabelecimento.', false);
    when 'concluir' then
      v_sit := p_dados->>'situacao';
      if v_sit not in ('procedente', 'improcedente', 'arquivada') then raise exception 'Escolha a conclusão.'; end if;
      if v_texto is null then raise exception 'Escreva a resposta ao denunciante.'; end if;
      update denuncias set situacao = v_sit, resposta = v_texto, concluida_em = now() where id = p_id;
      insert into andamentos (municipio_id, denuncia_id, autor_id, texto)
        values (d.municipio_id, p_id, auth.uid(), case v_sit when 'procedente' then 'Denúncia procedente: '
                                                             when 'improcedente' then 'Denúncia improcedente: '
                                                             else 'Denúncia arquivada: ' end || v_texto);
    when 'nota' then
      if v_texto is null then raise exception 'Escreva a anotação.'; end if;
      insert into andamentos (municipio_id, denuncia_id, autor_id, texto, publico)
        values (d.municipio_id, p_id, auth.uid(), v_texto, false);
    else
      raise exception 'Ação desconhecida.';
  end case;
  return (select situacao from denuncias where id = p_id);
end $$;

-- ---------------------------------------------------------------------
-- 8. Portal: acompanhar e complementar (protocolo + código)
-- ---------------------------------------------------------------------
create or replace function public.portal_acompanhar(p_municipio uuid, p_protocolo text, p_token text)
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare v_prot text := upper(regexp_replace(coalesce(p_protocolo, ''), '\s', '', 'g')); s solicitacoes; d denuncias;
begin
  if v_prot like 'P-%' then
    select * into s from solicitacoes where municipio_id = p_municipio and protocolo = v_prot and token_hash = hash_codigo(p_token);
    if not found then return null; end if;
    return jsonb_build_object(
      'tipo', 'pedido', 'id', s.id, 'protocolo', s.protocolo, 'situacao', s.situacao, 'recebida_em', s.recebida_em,
      'nome', coalesce(s.nome_fantasia, s.razao_social), 'cnpj', s.cnpj, 'risco', s.risco, 'pedido', s.tipo,
      'exigencia', case when s.situacao = 'pendente' then s.exigencia end, 'prazo', s.prazo, 'parecer', s.parecer,
      'provisoria_ate', s.provisoria_ate, 'codigo_verificacao', s.codigo_verificacao,
      'aberto', s.situacao in ('recebida', 'em_analise', 'pendente', 'vistoria'),
      'andamentos', coalesce((select jsonb_agg(jsonb_build_object('quando', a.quando, 'texto', a.texto) order by a.quando)
                                from andamentos a where a.solicitacao_id = s.id and a.publico), '[]'::jsonb),
      'anexos', coalesce((select jsonb_agg(jsonb_build_object('nome', x.nome, 'tipo', x.tipo, 'enviado_em', x.enviado_em)
                                           order by x.enviado_em)
                            from anexos x where x.solicitacao_id = s.id), '[]'::jsonb));
  elsif v_prot like 'D-%' then
    select * into d from denuncias where municipio_id = p_municipio and protocolo = v_prot and token_hash = hash_codigo(p_token);
    if not found then return null; end if;
    return jsonb_build_object(
      'tipo', 'denuncia', 'id', d.id, 'protocolo', d.protocolo, 'situacao', d.situacao, 'recebida_em', d.recebida_em,
      'categoria', d.categoria, 'resposta', d.resposta, 'aberto', d.situacao in ('aberta', 'apurando'),
      'andamentos', coalesce((select jsonb_agg(jsonb_build_object('quando', a.quando, 'texto', a.texto) order by a.quando)
                                from andamentos a where a.denuncia_id = d.id and a.publico), '[]'::jsonb),
      'anexos', coalesce((select jsonb_agg(jsonb_build_object('nome', x.nome, 'tipo', x.tipo, 'enviado_em', x.enviado_em)
                                           order by x.enviado_em)
                            from anexos x where x.denuncia_id = d.id), '[]'::jsonb));
  end if;
  return null;
end $$;

-- p_anexos: [{"tipo":"controle_pragas","nome":"cert.pdf","caminho":"<municipio>/solicitacoes/<id>/x.pdf","tamanho":123,"mime":"application/pdf"}]
create or replace function public.portal_complementar(p_municipio uuid, p_protocolo text, p_token text, p_texto text,
                                                      p_anexos jsonb default '[]'::jsonb)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare
  v_prot  text := upper(regexp_replace(coalesce(p_protocolo, ''), '\s', '', 'g'));
  v_texto text := nullif(trim(coalesce(p_texto, '')), '');
  s solicitacoes; d denuncias; v_pasta text; a jsonb; n int := 0; v_total int;
begin
  if jsonb_typeof(coalesce(p_anexos, '[]'::jsonb)) <> 'array' then raise exception 'Anexos inválidos.'; end if;
  if v_prot like 'P-%' then
    select * into s from solicitacoes where municipio_id = p_municipio and protocolo = v_prot
                                        and token_hash = hash_codigo(p_token) for update;
    if not found then raise exception 'Protocolo ou código de acompanhamento não confere.'; end if;
    if s.situacao not in ('recebida', 'em_analise', 'pendente', 'vistoria') then
      raise exception 'Este pedido já foi concluído e não recebe mais documentos.';
    end if;
    v_pasta := p_municipio || '/solicitacoes/' || s.id || '/';
    select count(*) into v_total from anexos where solicitacao_id = s.id;
  elsif v_prot like 'D-%' then
    select * into d from denuncias where municipio_id = p_municipio and protocolo = v_prot
                                     and token_hash = hash_codigo(p_token) for update;
    if not found then raise exception 'Protocolo ou código de acompanhamento não confere.'; end if;
    if d.situacao not in ('aberta', 'apurando') then raise exception 'Esta denúncia já foi concluída.'; end if;
    v_pasta := p_municipio || '/denuncias/' || d.id || '/';
    select count(*) into v_total from anexos where denuncia_id = d.id;
  else
    raise exception 'Protocolo ou código de acompanhamento não confere.';
  end if;
  if v_total + jsonb_array_length(coalesce(p_anexos, '[]'::jsonb)) > 30 then
    raise exception 'Limite de 30 arquivos por protocolo.';
  end if;

  for a in select * from jsonb_array_elements(coalesce(p_anexos, '[]'::jsonb)) loop
    if left(a->>'caminho', length(v_pasta)) <> v_pasta or a->>'caminho' like '%..%' then
      raise exception 'Caminho de arquivo inválido.';
    end if;
    insert into anexos (municipio_id, solicitacao_id, denuncia_id, tipo, nome, caminho, tamanho, mime)
    values (p_municipio, s.id, d.id, coalesce(nullif(a->>'tipo', ''), 'outros'), left(coalesce(a->>'nome', 'arquivo'), 200),
            a->>'caminho', (a->>'tamanho')::int, a->>'mime');
    n := n + 1;
  end loop;

  if v_texto is not null or n > 0 then
    insert into andamentos (municipio_id, solicitacao_id, denuncia_id, texto)
    values (p_municipio, s.id, d.id,
            case when v_texto is not null then 'Mensagem do requerente: "' || v_texto || '".' else '' end
            || case when v_texto is not null and n > 0 then ' ' else '' end
            || case when n = 1 then '1 arquivo anexado.' when n > 1 then n || ' arquivos anexados.' else '' end);
  end if;
  if s.id is not null and s.situacao = 'pendente' and (v_texto is not null or n > 0) then
    update solicitacoes set situacao = 'em_analise', prazo = current_date + 15 where id = s.id;
    insert into andamentos (municipio_id, solicitacao_id, texto)
      values (p_municipio, s.id, 'Complementação recebida. O pedido voltou para análise.');
  end if;
  return coalesce(s.situacao, d.situacao);
end $$;

-- Verificação pública da licença provisória (sem login)
create or replace function public.verificar_provisoria(p_codigo text)
returns table (valido boolean, situacao text, protocolo text, provisoria_ate date, concedida_em timestamptz,
               estabelecimento text, cnpj text, municipio text, uf text, orgao text)
language sql stable security definer set search_path = public as $$
  select s.provisoria_ate >= current_date and s.situacao in ('recebida', 'em_analise', 'pendente', 'vistoria'),
         case when s.situacao = 'deferida' then 'substituida'
              when s.situacao in ('indeferida', 'cancelada') then 'cancelada'
              when s.provisoria_ate < current_date then 'vencida' else 'vigente' end,
         s.protocolo, s.provisoria_ate, s.declarada_em, coalesce(s.nome_fantasia, s.razao_social), s.cnpj,
         m.nome, m.uf, m.orgao_nome
    from solicitacoes s join municipios m on m.id = s.municipio_id
   where s.codigo_verificacao = upper(trim(p_codigo))
$$;

-- ---------------------------------------------------------------------
-- 9. Fiscalização: roteiros de inspeção, autos e prazos
-- ---------------------------------------------------------------------
create table if not exists public.roteiros (
  id           uuid primary key default gen_random_uuid(),
  municipio_id uuid references public.municipios(id) on delete cascade,   -- null = padrão da plataforma
  codigo       text not null,
  nome         text not null,
  base_legal   text,
  cnaes        text[] not null default '{}',     -- prefixos atendidos; vazio = roteiro geral
  itens        jsonb not null check (jsonb_typeof(itens) = 'array'),   -- [{"id":"1.1","grupo":"…","texto":"…","critico":true}]
  ativo        boolean not null default true
);
create unique index if not exists roteiros_codigo_idx
  on public.roteiros (coalesce(municipio_id, '00000000-0000-0000-0000-000000000000'::uuid), codigo);

alter table public.inspecoes
  add column if not exists roteiro_id     uuid references public.roteiros(id),
  add column if not exists checklist      jsonb,          -- {"1.1":"C","1.2":"NC","1.3":"NA"}
  add column if not exists conformidade   numeric(5,1),   -- % de itens conformes entre os avaliados
  add column if not exists criticos_nc    int,            -- itens críticos não conformes
  add column if not exists denuncia_id    uuid references public.denuncias(id) on delete set null,
  add column if not exists solicitacao_id uuid references public.solicitacoes(id) on delete set null;

-- roteiro mais específico para as atividades do estabelecimento
create or replace function public.roteiro_sugerido(p_estabelecimento uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select r.id
    from estabelecimentos e
    join roteiros r on r.ativo and (r.municipio_id is null or r.municipio_id = e.municipio_id)
    left join lateral (select max(length(pf)) as casou
                         from unnest(r.cnaes) pf, unnest(array[e.cnae_principal] || e.cnaes_secundarios) c
                        where c like pf || '%') x on true
   where e.id = p_estabelecimento and (r.cnaes = '{}' or x.casou is not null)
   order by (r.cnaes <> '{}') desc, x.casou desc nulls last, (r.municipio_id is not null) desc
   limit 1
$$;

alter table public.autos
  add column if not exists ano            int,
  add column if not exists seq            int,
  add column if not exists situacao       text not null default 'em_aberto',
  add column if not exists autuado_nome   text,
  add column if not exists autuado_documento text,
  add column if not exists endereco       text,
  add column if not exists penalidade     text,
  add column if not exists valor_multa    numeric(12,2) check (valor_multa >= 0),
  add column if not exists defesa_ate     date,
  add column if not exists recebido_por   text,           -- quem recebeu a via (nome) ou recusa
  add column if not exists testemunhas    text,
  add column if not exists encerrado_em   timestamptz,
  add column if not exists encerrado_motivo text,
  add column if not exists codigo_verificacao text;

alter table public.autos drop constraint if exists autos_situacao_check;
alter table public.autos add constraint autos_situacao_check
  check (situacao in ('em_aberto', 'cumprido', 'descumprido', 'defesa', 'penalidade', 'arquivado', 'cancelado'));
create unique index if not exists autos_numero_idx on public.autos (municipio_id, tipo, ano, seq);
create index if not exists autos_estab_idx on public.autos (estabelecimento_id, lavrado_em desc);

create or replace function public.preparar_auto() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare e estabelecimentos; m municipios;
begin
  select * into m from municipios where id = new.municipio_id;
  new.lavrado_em := now();
  new.ano := ano_local();
  new.seq := proximo_numero(new.municipio_id, 'auto_' || new.tipo, new.ano);
  new.numero := lpad(new.seq::text, 4, '0') || '/' || new.ano;
  new.lavrado_por := coalesce(auth.uid(), new.lavrado_por);
  new.situacao := 'em_aberto';
  new.codigo_verificacao := gerar_codigo(4) || '-' || gerar_codigo(4);
  if new.estabelecimento_id is not null then
    select * into e from estabelecimentos where id = new.estabelecimento_id;
    if e.municipio_id <> new.municipio_id then raise exception 'Estabelecimento de outro município.'; end if;
    new.autuado_nome := coalesce(new.autuado_nome, e.razao_social, e.nome_fantasia);
    new.autuado_documento := coalesce(new.autuado_documento, e.cnpj);
    new.endereco := coalesce(new.endereco, concat_ws(', ', e.logradouro, e.numero, e.complemento, e.bairro));
  end if;
  if new.tipo = 'infracao' and new.defesa_ate is null then
    new.defesa_ate := current_date + m.prazo_defesa_dias;
  end if;
  return new;
end $$;

drop trigger if exists autos_preparar on public.autos;
create trigger autos_preparar before insert on public.autos
  for each row execute function public.preparar_auto();

-- auto lavrado não muda: só o andamento (situação, julgamento, encerramento)
create or replace function public.proteger_auto() returns trigger
language plpgsql as $$
begin
  if tg_op = 'DELETE' then raise exception 'Auto lavrado não pode ser excluído; cancele com motivo.'; end if;
  if row(new.id, new.municipio_id, new.inspecao_id, new.estabelecimento_id, new.tipo, new.numero, new.ano, new.seq,
         new.descricao, new.base_legal, new.prazo, new.lavrado_em, new.lavrado_por, new.autuado_nome,
         new.autuado_documento, new.endereco, new.defesa_ate, new.recebido_por, new.testemunhas, new.codigo_verificacao)
     is distinct from
     row(old.id, old.municipio_id, old.inspecao_id, old.estabelecimento_id, old.tipo, old.numero, old.ano, old.seq,
         old.descricao, old.base_legal, old.prazo, old.lavrado_em, old.lavrado_por, old.autuado_nome,
         old.autuado_documento, old.endereco, old.defesa_ate, old.recebido_por, old.testemunhas, old.codigo_verificacao) then
    raise exception 'Auto lavrado não pode ser alterado; só o andamento (situação, penalidade, encerramento).';
  end if;
  if old.situacao in ('cumprido', 'arquivado', 'cancelado') and new.situacao is distinct from old.situacao then
    raise exception 'Este auto já foi encerrado.';
  end if;
  if new.situacao in ('cumprido', 'descumprido', 'arquivado', 'cancelado') and new.situacao is distinct from old.situacao then
    new.encerrado_em := now();
    if new.situacao = 'cancelado' and nullif(trim(coalesce(new.encerrado_motivo, '')), '') is null then
      raise exception 'Informe o motivo do cancelamento.';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists autos_imutavel on public.autos;
create trigger autos_imutavel before update or delete on public.autos
  for each row execute function public.proteger_auto();

-- Inspeção: calcula a conformidade, lavra a notificação/interdição e liga pedido e denúncia
create or replace function public.preparar_inspecao() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_c int; v_nc int; v_crit int; r roteiros;
begin
  if new.checklist is not null and jsonb_typeof(new.checklist) = 'object' then
    select count(*) filter (where value = '"C"'), count(*) filter (where value = '"NC"')
      into v_c, v_nc from jsonb_each(new.checklist);
    new.conformidade := case when v_c + v_nc > 0 then round(100.0 * v_c / (v_c + v_nc), 1) end;
    if new.roteiro_id is not null then
      select * into r from roteiros where id = new.roteiro_id;
      select count(*) into v_crit
        from jsonb_array_elements(r.itens) i
       where coalesce((i->>'critico')::boolean, false) and new.checklist ->> (i->>'id') = 'NC';
      new.criticos_nc := v_crit;
    end if;
  end if;
  if new.denuncia_id is not null and not exists (select 1 from denuncias where id = new.denuncia_id and municipio_id = new.municipio_id) then
    new.denuncia_id := null;
  end if;
  if new.solicitacao_id is not null and not exists (select 1 from solicitacoes where id = new.solicitacao_id and municipio_id = new.municipio_id) then
    new.solicitacao_id := null;
  end if;
  return new;
end $$;

drop trigger if exists inspecoes_preparar on public.inspecoes;
create trigger inspecoes_preparar before insert on public.inspecoes
  for each row execute function public.preparar_inspecao();

create or replace function public.apos_inspecao() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_res text := case new.resultado when 'satisfatorio' then 'satisfatória' when 'com_exigencias' then 'com exigências'
                                          when 'interditado' then 'com interdição' when 'fechado' then 'estabelecimento fechado'
                                          else 'estabelecimento não localizado' end;
begin
  if new.estabelecimento_id is not null then
    if new.resultado = 'com_exigencias' and new.exigencias is not null then
      insert into autos (municipio_id, inspecao_id, estabelecimento_id, tipo, descricao, prazo, lavrado_por)
      values (new.municipio_id, new.id, new.estabelecimento_id, 'notificacao', new.exigencias, new.prazo_exigencias, new.fiscal_id);
    elsif new.resultado = 'interditado' then
      insert into autos (municipio_id, inspecao_id, estabelecimento_id, tipo, descricao, prazo, lavrado_por)
      values (new.municipio_id, new.id, new.estabelecimento_id, 'interdicao',
              coalesce(new.exigencias, new.observacoes, 'Interdição cautelar do estabelecimento.'), new.prazo_exigencias, new.fiscal_id);
    end if;
    -- retorno satisfatório: notificações em aberto foram cumpridas
    if new.motivo = 'retorno' and new.resultado = 'satisfatorio' then
      update autos set situacao = 'cumprido', encerrado_motivo = 'Exigências conferidas em inspeção de retorno.'
       where estabelecimento_id = new.estabelecimento_id and tipo = 'notificacao' and situacao = 'em_aberto';
    end if;
  end if;

  if new.denuncia_id is not null then
    update denuncias set inspecao_id = new.id, situacao = case when situacao = 'aberta' then 'apurando' else situacao end
     where id = new.denuncia_id;
    insert into andamentos (municipio_id, denuncia_id, autor_id, texto)
      values (new.municipio_id, new.denuncia_id, new.fiscal_id, 'Inspeção realizada no local: ' || v_res || '.');
  end if;

  if new.solicitacao_id is not null then
    insert into andamentos (municipio_id, solicitacao_id, autor_id, texto)
      values (new.municipio_id, new.solicitacao_id, new.fiscal_id, 'Vistoria realizada: ' || v_res
              || case when new.resultado = 'com_exigencias' then '. Exigências: ' || new.exigencias
                      || coalesce(' (prazo ' || to_char(new.prazo_exigencias, 'DD/MM/YYYY') || ')', '') else '' end || '.');
    if new.resultado = 'com_exigencias' then
      update solicitacoes set situacao = 'pendente', exigencia = new.exigencias,
             prazo = coalesce(new.prazo_exigencias, current_date + 30)
       where id = new.solicitacao_id and situacao in ('recebida', 'em_analise', 'vistoria');
    elsif new.resultado = 'satisfatorio' then
      update solicitacoes set situacao = 'em_analise' where id = new.solicitacao_id and situacao = 'vistoria';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists inspecoes_depois on public.inspecoes;
create trigger inspecoes_depois after insert on public.inspecoes
  for each row execute function public.apos_inspecao();

-- Prazos em aberto (autos, denúncias e pedidos)
create or replace view public.v_prazos
with (security_invoker = true) as
select 'auto'::text as origem, a.id, a.municipio_id, a.estabelecimento_id, a.tipo as subtipo,
       a.numero as referencia, a.descricao, coalesce(a.prazo, a.defesa_ate) as prazo, a.lavrado_por as responsavel_id
  from public.autos a
 where a.situacao in ('em_aberto', 'defesa') and coalesce(a.prazo, a.defesa_ate) is not null
union all
select 'denuncia', d.id, d.municipio_id, d.estabelecimento_id, d.categoria, d.protocolo, d.descricao, d.prazo, d.responsavel_id
  from public.denuncias d
 where d.situacao in ('aberta', 'apurando') and d.prazo is not null
union all
select 'pedido', s.id, s.municipio_id, s.estabelecimento_id, s.situacao, s.protocolo,
       coalesce(s.nome_fantasia, s.razao_social), s.prazo, s.analista_id
  from public.solicitacoes s
 where s.situacao in ('recebida', 'em_analise', 'pendente', 'vistoria') and s.prazo is not null;

-- Roteiros padrão da plataforma
insert into public.roteiros (municipio_id, codigo, nome, base_legal, cnaes, itens) values
(null, 'alimentos', 'Serviços e comércio de alimentos', 'RDC Anvisa nº 216/2004 e RDC Anvisa nº 275/2002',
 '{10,11,4621,4622,4623,4631,4632,4633,4634,4635,4636,4637,4639,4711,4712,4721,4722,4723,4724,4729,5611,5612,5620}',
 '[{"id":"1.1","grupo":"Edificação e instalações","texto":"Piso, paredes e teto de material liso, lavável e em bom estado de conservação"},
   {"id":"1.2","grupo":"Edificação e instalações","texto":"Aberturas da área de preparo protegidas com telas milimétricas; portas ajustadas","critico":true},
   {"id":"1.3","grupo":"Edificação e instalações","texto":"Iluminação adequada, com luminárias protegidas contra quebra"},
   {"id":"1.4","grupo":"Edificação e instalações","texto":"Ventilação que mantém o ambiente livre de fumaça, gordura e condensação"},
   {"id":"1.5","grupo":"Edificação e instalações","texto":"Lavatório exclusivo para as mãos na área de manipulação, com sabonete líquido, papel toalha e lixeira com pedal","critico":true},
   {"id":"1.6","grupo":"Edificação e instalações","texto":"Instalações sanitárias sem comunicação direta com a área de preparo, limpas e abastecidas"},
   {"id":"1.7","grupo":"Edificação e instalações","texto":"Ralos sifonados, com dispositivo de fechamento"},
   {"id":"2.1","grupo":"Higienização","texto":"Instalações, equipamentos, móveis e utensílios limpos e em bom estado","critico":true},
   {"id":"2.2","grupo":"Higienização","texto":"Saneantes regularizados na Anvisa, identificados e guardados longe dos alimentos"},
   {"id":"2.3","grupo":"Higienização","texto":"Registro das operações de limpeza e higienização"},
   {"id":"3.1","grupo":"Controle de vetores e pragas","texto":"Ausência de vetores e pragas urbanas ou de seus vestígios","critico":true},
   {"id":"3.2","grupo":"Controle de vetores e pragas","texto":"Certificado de controle de pragas por empresa especializada, dentro da validade"},
   {"id":"4.1","grupo":"Água","texto":"Abastecimento com água potável (rede pública ou potabilidade comprovada)","critico":true},
   {"id":"4.2","grupo":"Água","texto":"Reservatório tampado, íntegro e higienizado a cada 6 meses, com registro"},
   {"id":"4.3","grupo":"Água","texto":"Gelo produzido com água potável"},
   {"id":"5.1","grupo":"Resíduos","texto":"Coletores com tampa acionada sem contato manual, em número suficiente"},
   {"id":"5.2","grupo":"Resíduos","texto":"Resíduos retirados com frequência e guardados em local isolado da área de preparo"},
   {"id":"5.3","grupo":"Resíduos","texto":"Óleo de fritura usado com destinação adequada"},
   {"id":"6.1","grupo":"Manipuladores","texto":"Uniforme limpo, cabelos protegidos, unhas curtas e sem adornos"},
   {"id":"6.2","grupo":"Manipuladores","texto":"Manipuladores com lesões ou sintomas de doença afastados do contato com alimentos","critico":true},
   {"id":"6.3","grupo":"Manipuladores","texto":"Capacitação comprovada em higiene e boas práticas"},
   {"id":"7.1","grupo":"Matérias-primas e armazenamento","texto":"Matérias-primas de procedência conhecida, rotuladas e com registro quando exigido"},
   {"id":"7.2","grupo":"Matérias-primas e armazenamento","texto":"Produtos dentro do prazo de validade","critico":true},
   {"id":"7.3","grupo":"Matérias-primas e armazenamento","texto":"Armazenamento sobre estrados ou prateleiras, afastado do piso e das paredes"},
   {"id":"7.4","grupo":"Matérias-primas e armazenamento","texto":"Perecíveis na temperatura indicada pelo fabricante, com controle de temperatura","critico":true},
   {"id":"8.1","grupo":"Preparo e exposição","texto":"Cocção que atinge 70 °C no centro do alimento"},
   {"id":"8.2","grupo":"Preparo e exposição","texto":"Alimentos prontos mantidos acima de 60 °C ou abaixo de 5 °C","critico":true},
   {"id":"8.3","grupo":"Preparo e exposição","texto":"Alimentos expostos protegidos contra contaminação (vitrines, tampas, protetores)"},
   {"id":"8.4","grupo":"Preparo e exposição","texto":"Separação entre alimentos crus e prontos, sem contaminação cruzada","critico":true},
   {"id":"9.1","grupo":"Documentação","texto":"Manual de Boas Práticas e POPs disponíveis e implementados"},
   {"id":"9.2","grupo":"Documentação","texto":"Responsável pelas atividades de manipulação capacitado"},
   {"id":"9.3","grupo":"Documentação","texto":"Alvará sanitário afixado em local visível ao público"}]'::jsonb),
(null, 'saude', 'Serviços de saúde e de interesse à saúde', 'RDC Anvisa nº 63/2011, RDC Anvisa nº 222/2018 e RDC Anvisa nº 50/2002',
 '{86,75,87,9602,9609}',
 '[{"id":"1.1","grupo":"Estrutura","texto":"Ambientes limpos e conservados, com piso e paredes laváveis"},
   {"id":"1.2","grupo":"Estrutura","texto":"Pia para lavagem das mãos com sabonete líquido, papel toalha e lixeira com pedal","critico":true},
   {"id":"1.3","grupo":"Estrutura","texto":"Iluminação e ventilação adequadas às atividades"},
   {"id":"2.1","grupo":"Processamento de artigos","texto":"Artigos críticos esterilizados em autoclave, com registro e controle do ciclo","critico":true},
   {"id":"2.2","grupo":"Processamento de artigos","texto":"Agulhas, lâminas e materiais de uso único descartados após o uso","critico":true},
   {"id":"2.3","grupo":"Processamento de artigos","texto":"Artigos embalados e identificados com data de esterilização e validade"},
   {"id":"3.1","grupo":"Resíduos de serviços de saúde","texto":"Perfurocortantes descartados em coletor rígido próprio","critico":true},
   {"id":"3.2","grupo":"Resíduos de serviços de saúde","texto":"PGRSS elaborado e implantado"},
   {"id":"3.3","grupo":"Resíduos de serviços de saúde","texto":"Contrato de coleta e destinação dos resíduos com empresa licenciada"},
   {"id":"4.1","grupo":"Profissionais","texto":"Responsável técnico habilitado, com registro no conselho"},
   {"id":"4.2","grupo":"Profissionais","texto":"Uso de equipamentos de proteção individual"},
   {"id":"4.3","grupo":"Profissionais","texto":"Profissionais com vacinação em dia (hepatite B e tétano)"},
   {"id":"5.1","grupo":"Produtos e medicamentos","texto":"Produtos regularizados na Anvisa e dentro da validade","critico":true},
   {"id":"5.2","grupo":"Produtos e medicamentos","texto":"Medicamentos e produtos guardados na temperatura adequada"},
   {"id":"6.1","grupo":"Documentação","texto":"Registros de atendimento e de procedimentos"},
   {"id":"6.2","grupo":"Documentação","texto":"Certificados de controle de pragas e de higienização do reservatório de água"},
   {"id":"6.3","grupo":"Documentação","texto":"Alvará sanitário afixado em local visível ao público"}]'::jsonb),
(null, 'geral', 'Roteiro geral', 'Legislação sanitária municipal e Lei nº 6.437/1977', '{}',
 '[{"id":"1.1","grupo":"Instalações","texto":"Ambiente limpo e conservado (piso, paredes e teto)"},
   {"id":"1.2","grupo":"Instalações","texto":"Iluminação e ventilação adequadas"},
   {"id":"1.3","grupo":"Instalações","texto":"Instalações sanitárias limpas e abastecidas"},
   {"id":"1.4","grupo":"Instalações","texto":"Pia para lavagem das mãos com sabonete e papel toalha"},
   {"id":"2.1","grupo":"Saneamento","texto":"Ausência de vetores e pragas urbanas","critico":true},
   {"id":"2.2","grupo":"Saneamento","texto":"Certificado de controle de pragas dentro da validade"},
   {"id":"2.3","grupo":"Saneamento","texto":"Água potável e reservatório higienizado"},
   {"id":"2.4","grupo":"Saneamento","texto":"Resíduos acondicionados e destinados corretamente"},
   {"id":"3.1","grupo":"Produtos","texto":"Produtos regularizados e dentro da validade","critico":true},
   {"id":"3.2","grupo":"Produtos","texto":"Produtos guardados de forma organizada, longe do piso e de saneantes"},
   {"id":"4.1","grupo":"Documentação","texto":"Alvará sanitário afixado em local visível ao público"},
   {"id":"4.2","grupo":"Documentação","texto":"Documentos de funcionamento disponíveis à fiscalização"}]'::jsonb)
on conflict (coalesce(municipio_id, '00000000-0000-0000-0000-000000000000'::uuid), codigo)
do update set nome = excluded.nome, base_legal = excluded.base_legal, cnaes = excluded.cnaes, itens = excluded.itens;

-- ---------------------------------------------------------------------
-- 10. Cobrança: lançamentos e troca de arquivos com o sistema de arrecadação
-- ---------------------------------------------------------------------
create table if not exists public.lotes_arrecadacao (
  id           uuid primary key default gen_random_uuid(),
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  tipo         text not null check (tipo in ('exportacao', 'retorno')),
  arquivo      text,
  quantidade   int not null default 0,
  valor_total  numeric(14,2) not null default 0,
  observacao   text,
  criado_em    timestamptz not null default now(),
  criado_por   uuid references auth.users(id)
);

create table if not exists public.lancamentos (
  id                 uuid primary key default gen_random_uuid(),
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  identificador      text not null unique,          -- referência na troca de arquivos: VS2026000123
  estabelecimento_id uuid not null references public.estabelecimentos(id) on delete restrict,
  exercicio          int not null,
  taxa_id            uuid references public.taxas(id),
  codigo             text not null,
  descricao          text not null,
  codigo_receita     text,
  base_legal         text,
  tabela             text,
  item               text,
  porte              text,
  quantidade         numeric(14,4),
  unidade            text,
  valor              numeric(12,2) not null check (valor >= 0),
  vencimento         date,
  origem             text not null default 'lote' check (origem in ('lote', 'alvara', 'pedido', 'manual')),
  situacao           text not null default 'pendente' check (situacao in ('pendente', 'exportado', 'pago', 'cancelado')),
  lote_id            uuid references public.lotes_arrecadacao(id),
  retorno_id         uuid references public.lotes_arrecadacao(id),
  documento_arrecadacao text,                        -- nº do DAM no sistema da prefeitura
  pago_em            date,
  valor_pago         numeric(12,2),
  cancelado_motivo   text,
  criado_em          timestamptz not null default now(),
  criado_por         uuid references auth.users(id)
);
create unique index if not exists lancamentos_unico_idx on public.lancamentos (estabelecimento_id, exercicio, taxa_id)
  where situacao <> 'cancelado';
create index if not exists lancamentos_situacao_idx on public.lancamentos (municipio_id, exercicio, situacao);

create or replace function public.gerar_lancamentos(p_municipio uuid, p_exercicio int, p_estabelecimento uuid default null,
    p_situacoes text[] default '{em_dia,vencendo,vencido,sem_alvara,provisorio}', p_vencimento date default null,
    p_origem text default 'lote')
returns table (estabelecimentos int, lancamentos int, valor numeric)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare
  m municipios; r record; v_ven date; n_l int := 0; tot numeric := 0; ests uuid[] := '{}';
begin
  if not tem_papel(p_municipio, '{admin,coordenacao}') then raise exception 'Só a coordenação gera lançamentos.'; end if;
  if p_exercicio not between 2000 and 2100 then raise exception 'Exercício inválido.'; end if;
  select * into m from municipios where id = p_municipio;
  v_ven := coalesce(p_vencimento, current_date + m.vencimento_dias);
  for r in
    select v.id as est, t.taxa_id, t.codigo, t.descricao, t.base_legal, t.tabela, t.item, t.porte, t.quantidade,
           t.unidade, t.valor, tx.codigo_receita
      from v_estabelecimentos v
      cross join lateral taxas_devidas(v.id, p_exercicio) t
      join taxas tx on tx.id = t.taxa_id
     where v.municipio_id = p_municipio
       and (p_estabelecimento is null or v.id = p_estabelecimento)
       and v.situacao = any(p_situacoes)
       and t.tipo <> 'evento'
       and t.valor > 0
       and not exists (select 1 from lancamentos l where l.estabelecimento_id = v.id and l.exercicio = p_exercicio
                                                    and l.taxa_id = t.taxa_id and l.situacao <> 'cancelado')
  loop
    insert into lancamentos (municipio_id, identificador, estabelecimento_id, exercicio, taxa_id, codigo, descricao,
                             codigo_receita, base_legal, tabela, item, porte, quantidade, unidade, valor, vencimento,
                             origem, criado_por)
    values (p_municipio, 'VS' || p_exercicio || lpad(proximo_numero(p_municipio, 'lancamento', p_exercicio)::text, 6, '0'),
            r.est, p_exercicio, r.taxa_id, r.codigo, r.descricao, r.codigo_receita, r.base_legal, r.tabela, r.item,
            r.porte, r.quantidade, r.unidade, r.valor, v_ven, p_origem, auth.uid());
    n_l := n_l + 1;
    tot := tot + r.valor;
    if not r.est = any(ests) then ests := ests || r.est; end if;
  end loop;
  return query select coalesce(array_length(ests, 1), 0), n_l, tot;
end $$;

create or replace function public.exportar_lancamentos(p_municipio uuid, p_exercicio int default null, p_arquivo text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_lote uuid; n int; tot numeric;
begin
  if not tem_papel(p_municipio, '{admin,coordenacao}') then raise exception 'Só a coordenação exporta lançamentos.'; end if;
  select count(*), coalesce(sum(valor), 0) into n, tot from lancamentos
   where municipio_id = p_municipio and situacao = 'pendente' and (p_exercicio is null or exercicio = p_exercicio);
  if n = 0 then raise exception 'Não há lançamentos pendentes de exportação.'; end if;
  insert into lotes_arrecadacao (municipio_id, tipo, arquivo, quantidade, valor_total, criado_por)
  values (p_municipio, 'exportacao', p_arquivo, n, tot, auth.uid()) returning id into v_lote;
  update lancamentos set situacao = 'exportado', lote_id = v_lote
   where municipio_id = p_municipio and situacao = 'pendente' and (p_exercicio is null or exercicio = p_exercicio);
  return v_lote;
end $$;

-- Baixa pelo arquivo de retorno do sistema de arrecadação.
-- p_linhas: [{"identificador":"VS2026000001","valor_pago":123.45,"pago_em":"2026-12-10","documento":"DAM 991"}]
--   ou, sem identificador: {"cnpj":"…","exercicio":2026,"codigo_receita":"1120", …}
create or replace function public.registrar_pagamentos(p_municipio uuid, p_linhas jsonb, p_arquivo text default null)
returns table (linha int, identificador text, resultado text, ok boolean)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare
  v_lote uuid; r record; l lancamentos; v_valor numeric; v_data date; n int := 0; tot numeric := 0; v_msg text;
begin
  if not tem_papel(p_municipio, '{admin,coordenacao}') then raise exception 'Só a coordenação registra pagamentos.'; end if;
  if jsonb_typeof(p_linhas) <> 'array' then raise exception 'Arquivo sem linhas.'; end if;
  insert into lotes_arrecadacao (municipio_id, tipo, arquivo, criado_por) values (p_municipio, 'retorno', p_arquivo, auth.uid())
  returning id into v_lote;

  for r in select x.value as j, x.ordinality::int as i from jsonb_array_elements(p_linhas) with ordinality x loop
    l := null;
    begin
      v_valor := nullif(r.j->>'valor_pago', '')::numeric;
      v_data := nullif(r.j->>'pago_em', '')::date;
    exception when others then
      return query select r.i, r.j->>'identificador', 'valor ou data em formato inválido', false;
      continue;
    end;
    if nullif(r.j->>'identificador', '') is not null then
      select * into l from lancamentos x where x.municipio_id = p_municipio and x.identificador = upper(trim(r.j->>'identificador'));
    else
      select x.* into l from lancamentos x join estabelecimentos e on e.id = x.estabelecimento_id
       where x.municipio_id = p_municipio and e.cnpj = normalizar_cnpj(r.j->>'cnpj')
         and x.exercicio = (r.j->>'exercicio')::int and x.codigo_receita = trim(r.j->>'codigo_receita')
         and x.situacao in ('pendente', 'exportado')
       order by x.criado_em limit 1;
    end if;
    if l.id is null then
      return query select r.i, r.j->>'identificador', 'lançamento não encontrado', false; continue;
    elsif l.situacao = 'pago' then
      return query select r.i, l.identificador, 'já estava pago', false; continue;
    elsif l.situacao = 'cancelado' then
      return query select r.i, l.identificador, 'lançamento cancelado', false; continue;
    end if;
    update lancamentos set situacao = 'pago', pago_em = coalesce(v_data, current_date), valor_pago = coalesce(v_valor, l.valor),
           documento_arrecadacao = coalesce(nullif(trim(r.j->>'documento'), ''), documento_arrecadacao), retorno_id = v_lote
     where id = l.id;
    n := n + 1; tot := tot + coalesce(v_valor, l.valor);
    v_msg := case when v_valor is not null and v_valor < l.valor
                  then 'pago com valor menor (' || to_char(v_valor, 'FM999G999G990D00') || ' de ' || to_char(l.valor, 'FM999G999G990D00') || ')'
                  else 'pago' end;
    return query select r.i, l.identificador, v_msg, true;
  end loop;
  update lotes_arrecadacao set quantidade = n, valor_total = tot where id = v_lote;
end $$;

create or replace function public.cancelar_lancamento(p_id uuid, p_motivo text)
returns void language plpgsql security definer set search_path = public as $$
declare l lancamentos;
begin
  select * into l from lancamentos where id = p_id for update;
  if not found or not tem_papel(l.municipio_id, '{admin,coordenacao}') then raise exception 'Lançamento não encontrado.'; end if;
  if l.situacao = 'pago' then raise exception 'Lançamento pago não pode ser cancelado.'; end if;
  if nullif(trim(coalesce(p_motivo, '')), '') is null then raise exception 'Informe o motivo do cancelamento.'; end if;
  update lancamentos set situacao = 'cancelado', cancelado_motivo = trim(p_motivo) where id = p_id;
end $$;

-- ---------------------------------------------------------------------
-- 11. Situação "provisorio" (licença provisória vigente, sem alvará)
-- ---------------------------------------------------------------------
drop view if exists public.v_panorama;
drop view if exists public.v_estabelecimentos;

create view public.v_estabelecimentos
with (security_invoker = true) as
with ult as (
  select distinct on (l.estabelecimento_id)
         l.estabelecimento_id, l.id as licenca_id, l.numero, l.ano, l.valida_ate, l.codigo_verificacao
    from public.licencas l
   where l.situacao = 'vigente' and l.estabelecimento_id is not null
   order by l.estabelecimento_id, l.valida_ate desc
),
prov as (
  select distinct on (s.estabelecimento_id)
         s.estabelecimento_id, s.id as solicitacao_id, s.provisoria_ate, s.codigo_verificacao as provisoria_codigo
    from public.solicitacoes s
   where s.provisoria_ate >= current_date and s.situacao in ('recebida', 'em_analise', 'pendente', 'vistoria')
     and s.estabelecimento_id is not null
   order by s.estabelecimento_id, s.provisoria_ate desc
),
den as (
  select estabelecimento_id, count(*)::int as denuncias_abertas
    from public.denuncias where situacao in ('aberta', 'apurando') and estabelecimento_id is not null
   group by 1
),
insp as (
  select distinct on (estabelecimento_id) estabelecimento_id, realizada_em, resultado, prazo_exigencias
    from public.inspecoes where estabelecimento_id is not null
   order by estabelecimento_id, realizada_em desc
),
base as (
  select e.*,
         m.dias_aviso_vencimento,
         ult.licenca_id, ult.numero as alvara_numero, ult.ano as alvara_ano, ult.valida_ate, ult.codigo_verificacao,
         prov.solicitacao_id as provisoria_solicitacao_id, prov.provisoria_ate, prov.provisoria_codigo,
         coalesce(den.denuncias_abertas, 0) as denuncias_abertas,
         insp.realizada_em as ultima_inspecao_em, insp.resultado as ultima_inspecao_resultado,
         insp.prazo_exigencias,
         coalesce(e.porte_visa, public.porte_calculado(e.municipio_id, e.area_m2, e.empregados, e.capital_social))
           as porte_sanitario,
         case
           when e.risco = 'nao_sujeito' then 'nao_sujeito'
           when coalesce(e.situacao_receita, '02') <> '02' and (ult.valida_ate is null or ult.valida_ate < current_date) then 'encerrado'
           when e.competencia = 'estado' and (ult.valida_ate is null or ult.valida_ate < current_date) then 'estadual'
           when (ult.valida_ate is null or ult.valida_ate < current_date) and prov.provisoria_ate is not null then 'provisorio'
           when ult.valida_ate is null then 'sem_alvara'
           when ult.valida_ate < current_date then 'vencido'
           when ult.valida_ate < current_date + m.dias_aviso_vencimento then 'vencendo'
           else 'em_dia'
         end as situacao
    from public.estabelecimentos e
    join public.municipios m on m.id = e.municipio_id
    left join ult  on ult.estabelecimento_id = e.id
    left join prov on prov.estabelecimento_id = e.id
    left join den  on den.estabelecimento_id = e.id
    left join insp on insp.estabelecimento_id = e.id
)
select base.*,
       case when situacao in ('sem_alvara', 'vencido')
            then greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date))
            else 0 end as dias_irregular,
       -- pontuação da fila: risco pesa mais; tempo irregular soma até 2 anos; denúncia aberta e
       -- exigência com prazo vencido puxam para cima
       case when situacao in ('sem_alvara', 'vencido', 'vencendo') then
         public.risco_ordem(risco) * 30
         + least(greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date)) / 30, 24) * 2
         + denuncias_abertas * 25
         + case when prazo_exigencias < current_date and ultima_inspecao_resultado = 'com_exigencias' then 15 else 0 end
         + case when situacao = 'vencendo' then -20 else 0 end
       else 0 end as prioridade
  from base;

create view public.v_panorama
with (security_invoker = true) as
select municipio_id,
       count(*) filter (where coalesce(situacao_receita, '02') = '02')                as empresas_ativas,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual')) as sujeitas,
       count(*) filter (where situacao = 'em_dia')                                     as em_dia,
       count(*) filter (where situacao = 'vencendo')                                   as vencendo,
       count(*) filter (where situacao = 'vencido')                                    as vencidas,
       count(*) filter (where situacao = 'sem_alvara')                                 as sem_alvara,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'alto')  as risco_alto,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'medio') as risco_medio,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'baixo') as risco_baixo,
       sum(denuncias_abertas)::int                                                     as denuncias_abertas,
       count(*) filter (where situacao = 'estadual')                                   as estaduais,
       count(*) filter (where situacao = 'provisorio')                                 as provisorios
  from public.v_estabelecimentos
 group by municipio_id;

create or replace function public.receita_estimada(p_municipio uuid, p_ano int default null)
returns table (situacao text, risco public.risco, estabelecimentos int, valor numeric)
language sql stable set search_path = public as $$
  select v.situacao, v.risco, count(distinct v.id)::int, coalesce(sum(t.valor), 0)
    from v_estabelecimentos v
    left join lateral taxas_devidas(v.id, p_ano) t on true
   where v.municipio_id = p_municipio
     and v.situacao in ('em_dia', 'vencendo', 'vencido', 'sem_alvara', 'provisorio')
   group by 1, 2
$$;

-- ---------------------------------------------------------------------
-- 12. RLS e permissões
-- ---------------------------------------------------------------------
alter table public.numeracao           enable row level security;
alter table public.solicitacoes        enable row level security;
alter table public.documentos_exigidos enable row level security;
alter table public.andamentos          enable row level security;
alter table public.anexos              enable row level security;
alter table public.roteiros            enable row level security;
alter table public.lotes_arrecadacao   enable row level security;
alter table public.lancamentos         enable row level security;

-- leitura para membros do município; escrita só pelas funções (exceto onde indicado)
do $$
declare t text;
begin
  foreach t in array array['solicitacoes', 'documentos_exigidos', 'andamentos', 'anexos', 'lotes_arrecadacao', 'lancamentos'] loop
    execute format('drop policy if exists %1$s_ler on public.%1$s', t);
    execute format('create policy %1$s_ler on public.%1$s for select to authenticated
                    using (municipio_id in (select public.meus_municipios()))', t);
  end loop;
end $$;

drop policy if exists documentos_exigidos_gerir on public.documentos_exigidos;
create policy documentos_exigidos_gerir on public.documentos_exigidos for all to authenticated
  using (public.tem_papel(municipio_id, '{admin,coordenacao}'))
  with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));

-- equipe anexa documentos recebidos no balcão
drop policy if exists anexos_inserir on public.anexos;
create policy anexos_inserir on public.anexos for insert to authenticated
  with check (public.tem_papel(municipio_id, '{admin,coordenacao,fiscal,atendimento}') and enviado_por = auth.uid());

drop policy if exists roteiros_ler on public.roteiros;
create policy roteiros_ler on public.roteiros for select to authenticated
  using (municipio_id is null or municipio_id in (select public.meus_municipios()));
drop policy if exists roteiros_gerir on public.roteiros;
create policy roteiros_gerir on public.roteiros for all to authenticated
  using (municipio_id is not null and public.tem_papel(municipio_id, '{admin,coordenacao}'))
  with check (municipio_id is not null and public.tem_papel(municipio_id, '{admin,coordenacao}'));

-- autos: andamento (situação, penalidade) pela fiscalização; o gatilho protege o resto
drop policy if exists autos_editar on public.autos;
create policy autos_editar on public.autos for update to authenticated
  using (public.tem_papel(municipio_id, '{admin,coordenacao,fiscal}'));

-- inscrição municipal e dados fiscais do estabelecimento: já cobertos por estabelecimentos_editar

-- arquivos dos pedidos e denúncias: pasta = municipio_id
drop policy if exists documentos_ler on storage.objects;
create policy documentos_ler on storage.objects for select to authenticated
  using (bucket_id = 'documentos' and (storage.foldername(name))[1]::uuid in (select public.meus_municipios()));
drop policy if exists documentos_enviar on storage.objects;
create policy documentos_enviar on storage.objects for insert to authenticated
  with check (bucket_id = 'documentos'
              and public.tem_papel(((storage.foldername(name))[1])::uuid, '{admin,coordenacao,fiscal,atendimento}'));

grant select on public.solicitacoes, public.documentos_exigidos, public.andamentos, public.anexos, public.roteiros,
  public.lotes_arrecadacao, public.lancamentos to authenticated;
grant insert on public.anexos to authenticated;
grant insert, update, delete on public.documentos_exigidos, public.roteiros to authenticated;
grant update on public.autos to authenticated;
grant all on public.numeracao, public.solicitacoes, public.documentos_exigidos, public.andamentos, public.anexos,
  public.roteiros, public.lotes_arrecadacao, public.lancamentos to service_role;
grant select on public.v_estabelecimentos, public.v_panorama, public.v_prazos to authenticated, service_role;

-- funções internas: ninguém chama direto
revoke execute on function public.proximo_numero(uuid, text, int), public.gerar_codigo(int),
  public._criar_solicitacao(uuid, jsonb, text, uuid), public._criar_denuncia(uuid, jsonb, text, uuid),
  public.semear_documentos_exigidos(uuid) from public, anon, authenticated;
-- portal: só o servidor do sistema (chave de serviço)
revoke execute on function public.portal_solicitar(uuid, jsonb), public.portal_denunciar(uuid, jsonb),
  public.portal_acompanhar(uuid, text, text), public.portal_complementar(uuid, text, text, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.portal_solicitar(uuid, jsonb), public.portal_denunciar(uuid, jsonb),
  public.portal_acompanhar(uuid, text, text), public.portal_complementar(uuid, text, text, text, jsonb),
  public.analisar_atividades(uuid, text[]), public.documentos_requeridos(uuid, text[], public.risco, text),
  public.risco_com_respostas(uuid, text, jsonb) to service_role;
-- equipe
revoke execute on function public.registrar_solicitacao(uuid, jsonb), public.tramitar_solicitacao(uuid, text, text, date),
  public.deferir_solicitacao(uuid, uuid), public.registrar_denuncia(uuid, jsonb),
  public.tramitar_denuncia(uuid, text, text, jsonb), public.gerar_lancamentos(uuid, int, uuid, text[], date, text),
  public.exportar_lancamentos(uuid, int, text), public.registrar_pagamentos(uuid, jsonb, text),
  public.cancelar_lancamento(uuid, text), public.analisar_atividades(uuid, text[]),
  public.documentos_requeridos(uuid, text[], public.risco, text), public.risco_com_respostas(uuid, text, jsonb),
  public.roteiro_sugerido(uuid), public.receita_estimada(uuid, int) from public, anon;
grant execute on function public.registrar_solicitacao(uuid, jsonb), public.tramitar_solicitacao(uuid, text, text, date),
  public.deferir_solicitacao(uuid, uuid), public.registrar_denuncia(uuid, jsonb),
  public.tramitar_denuncia(uuid, text, text, jsonb), public.gerar_lancamentos(uuid, int, uuid, text[], date, text),
  public.exportar_lancamentos(uuid, int, text), public.registrar_pagamentos(uuid, jsonb, text),
  public.cancelar_lancamento(uuid, text), public.analisar_atividades(uuid, text[]),
  public.documentos_requeridos(uuid, text[], public.risco, text), public.risco_com_respostas(uuid, text, jsonb),
  public.roteiro_sugerido(uuid), public.receita_estimada(uuid, int) to authenticated, service_role;
-- verificação pública
revoke execute on function public.verificar_provisoria(text) from public;
grant execute on function public.verificar_provisoria(text) to anon, authenticated, service_role;

-- Atualização 17/12/2026
-- migrations/20261217000008_operacao.sql
-- A minuta não altera taxas, saldos ou vigência. Operação com as regras ativas do município.
alter table public.veiculos add column if not exists renavam text check (renavam ~ '^[0-9]{11}$');
create unique index if not exists veiculos_renavam_idx on public.veiculos(municipio_id,renavam) where renavam is not null;
alter table public.veiculos drop constraint if exists veiculos_tipo_carga_check;
alter table public.veiculos add constraint veiculos_tipo_carga_check check(tipo_carga in ('alimentos','produtos_saude','misto','agua','pacientes'));
create index if not exists inspecao_veiculo_data on public.inspecoes(veiculo_id,realizada_em desc) where veiculo_id is not null;

create or replace function public.validar_veiculo() returns trigger
language plpgsql set search_path=public as $$
begin
  new.placa:=upper(regexp_replace(new.placa,'[ -]','','g'));
  if new.placa !~ '^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$' then raise exception 'Placa inválida.'; end if;
  if tg_op='UPDATE' and (old.placa,old.municipio_id) is distinct from (new.placa,new.municipio_id) then raise exception 'A placa e o município identificam o veículo.'; end if;
  if new.estabelecimento_id is not null and not exists(select 1 from estabelecimentos where id=new.estabelecimento_id and municipio_id=new.municipio_id) then raise exception 'Empresa fora do município.'; end if;
  return new;
end $$;
drop trigger if exists validar_veiculo on public.veiculos;
create trigger validar_veiculo before insert or update on public.veiculos for each row execute function public.validar_veiculo();

create or replace function public.validar_ato_veiculo() returns trigger
language plpgsql set search_path=public as $$
declare v veiculos; ultima inspecoes;
begin
  if new.veiculo_id is null then return new; end if;
  select * into v from veiculos where id=new.veiculo_id and municipio_id=new.municipio_id for update;
  if not found then raise exception 'Veículo não encontrado no município.'; end if;
  if tg_table_name='licencas' then
    if new.valida_ate < (now() at time zone 'America/Fortaleza')::date then raise exception 'Validade no passado.'; end if;
    select * into ultima from inspecoes where veiculo_id=v.id and municipio_id=v.municipio_id order by realizada_em desc, criado_em desc limit 1;
    if ultima.resultado is distinct from 'satisfatorio' then raise exception 'Confira a vistoria do veículo. É necessário resultado satisfatório.'; end if;
    if exists(select 1 from licencas where veiculo_id=v.id and situacao='vigente' and
      (valida_ate>=new.valida_ate or emitida_em>=ultima.realizada_em)) then raise exception 'Renovação requer nova vistoria e validade posterior.'; end if;
  end if;
  return new;
end $$;
drop trigger if exists conferir_ato_veiculo on public.inspecoes;
create trigger conferir_ato_veiculo before insert on public.inspecoes for each row execute function public.validar_ato_veiculo();
drop trigger if exists conferir_ato_veiculo on public.licencas;
create trigger conferir_ato_veiculo before insert on public.licencas for each row execute function public.validar_ato_veiculo();

alter table public.lancamentos add column if not exists veiculo_id uuid references public.veiculos(id) on delete restrict;
drop index if exists public.lancamentos_unico_idx;
create unique index lancamentos_unico_idx on public.lancamentos(estabelecimento_id,exercicio,taxa_id) where situacao<>'cancelado' and veiculo_id is null;
create unique index if not exists lancamentos_veiculo_ano on public.lancamentos(veiculo_id,exercicio) where situacao<>'cancelado' and veiculo_id is not null;
create or replace function public.lancar_veiculo(p_municipio uuid,p_veiculo uuid,p_taxa uuid,p_vencimento date)
returns text language plpgsql security definer set search_path=public as $$
declare v veiculos; t taxas; m municipios; u unidades_fiscais; hoje date:=(now() at time zone 'America/Fortaleza')::date;
  ano_atual int:=extract(year from hoje); valor_final numeric; ref text;
begin
 if not tem_papel(p_municipio,'{admin,coordenacao}') then raise exception 'Sem permissão para lançar.'; end if;
 if p_vencimento is null or p_vencimento<hoje then raise exception 'Confira o vencimento.'; end if;
 select * into v from veiculos where municipio_id=p_municipio and id=p_veiculo for update;
 if v.estabelecimento_id is null or not exists(select 1 from estabelecimentos where municipio_id=p_municipio and id=v.estabelecimento_id and coalesce(situacao_receita,'02')='02')
 then raise exception 'Vincule um estabelecimento ativo do município.'; end if;
 select * into m from municipios where id=p_municipio;
 select * into t from taxas where municipio_id=p_municipio and id=p_taxa and aplica_a='veiculo' and ativa and cobranca='anual' and calculo='fixo';
 if t.id is null or t.valor<=0 or nullif(trim(t.codigo_receita),'') is null then raise exception 'Confira a taxa ativa e o código da receita.'; end if;
 if m.slug='cururupu' and t.codigo<>(case when v.tipo_carga='pacientes' then 'XXI-37' else 'XXI-36' end) then raise exception 'Taxa incompatível com o transporte.'; end if;
 if exists(select 1 from lancamentos where veiculo_id=v.id and exercicio=ano_atual and situacao<>'cancelado') then raise exception 'Veículo já lançado neste exercício.'; end if;
 valor_final:=t.valor;
 if t.em_unidade_fiscal then
   select * into u from unidades_fiscais where municipio_id=p_municipio and ano=ano_atual;
   if u.valor is null or u.estimado then raise exception 'É necessário confirmar a unidade fiscal deste exercício.'; end if;
   valor_final:=round(t.valor*u.valor,2);
 end if;
 ref:='VT'||ano_atual||'-'||upper(replace(gen_random_uuid()::text,'-',''));
 insert into lancamentos(municipio_id,identificador,estabelecimento_id,veiculo_id,exercicio,taxa_id,codigo,descricao,codigo_receita,base_legal,tabela,item,quantidade,unidade,valor,vencimento,origem,criado_por)
 values (p_municipio,ref,v.estabelecimento_id,v.id,ano_atual,t.id,t.codigo,t.descricao||' • '||v.placa,t.codigo_receita,t.base_legal,t.tabela,t.item,t.valor,case when t.em_unidade_fiscal then m.unidade_fiscal_sigla else 'R$' end,valor_final,p_vencimento,'manual',auth.uid());
 return ref;
end $$;
revoke all on function public.lancar_veiculo(uuid,uuid,uuid,date) from public,anon;
grant execute on function public.lancar_veiculo(uuid,uuid,uuid,date) to authenticated;
-- Histórico legado separado dos alvarás emitidos pela plataforma, sem novos QR codes.
create table if not exists public.alvaras_anteriores (
  municipio_id uuid not null references public.municipios,
  estabelecimento_id uuid not null references public.estabelecimentos,
  numero text not null, emitido date not null, validade date not null check(validade>=emitido),
  importado_em timestamptz not null default now(), primary key(municipio_id,estabelecimento_id,numero,emitido)
);
alter table public.alvaras_anteriores enable row level security;
drop policy if exists anteriores_ler on public.alvaras_anteriores;
create policy anteriores_ler on public.alvaras_anteriores for select to authenticated using(municipio_id in (select public.meus_municipios()));
grant select on public.alvaras_anteriores to authenticated;
create or replace function public.importar_cadastro(p_municipio uuid,p_tipo text,p_linhas jsonb)
returns int language plpgsql security definer set search_path=public as $$
declare j jsonb; doc text; c text; e uuid; n int:=0; afetados int; i int:=1; nome text; im text;
begin
 if not tem_papel(p_municipio,'{admin,coordenacao}') then raise exception 'Sem permissão para importar.'; end if;
 if p_tipo is null or p_tipo not in ('empresas','veiculos','alvaras') or jsonb_typeof(p_linhas) is distinct from 'array' or jsonb_array_length(p_linhas) not between 1 and 5000 then raise exception 'Lote inválido.'; end if;
 for j in select value from jsonb_array_elements(p_linhas) loop
  i:=i+1;
  doc:=normalizar_cnpj(j->>'cnpj');
  if coalesce(cnpj_valido(doc),false)=false then raise exception 'CNPJ inválido na linha %',i; end if;
  select id into e from estabelecimentos where municipio_id=p_municipio and cnpj=doc;
  if p_tipo='empresas' then
   c:=nullif(j->>'cnae',''); nome:=nullif(trim(j->>'razao_social'),''); im:=nullif(trim(j->>'inscricao_municipal'),'');
   if nome is null then raise exception 'Razão social ausente na linha %',i; end if;
   if c is not null and not exists(select 1 from cnaes where codigo=c) then raise exception 'CNAE não cadastrado na linha %',i; end if;
   insert into estabelecimentos as a(municipio_id,cnpj,razao_social,nome_fantasia,cnae_principal,inscricao_municipal,logradouro,bairro,numero,origem)
   values(p_municipio,doc,nome,nullif(j->>'nome_fantasia',''),c,im,nullif(j->>'logradouro',''),nullif(j->>'bairro',''),nullif(j->>'numero',''),'planilha')
   on conflict(municipio_id,cnpj) do update set inscricao_municipal=excluded.inscricao_municipal
   where nullif(trim(a.inscricao_municipal),'') is null and excluded.inscricao_municipal is not null;
  elsif e is null then raise exception 'Empresa não encontrada na linha %',i;
  elsif p_tipo='veiculos' then
   insert into veiculos(municipio_id,estabelecimento_id,placa,renavam,descricao,tipo_carga,refrigerado)
    values(p_municipio,e,j->>'placa',nullif(j->>'renavam',''),nullif(j->>'descricao',''),j->>'tipo_carga',coalesce((j->>'refrigerado')::boolean,false))
    on conflict(municipio_id,placa) do nothing;
  else
   if nullif(trim(j->>'numero'),'') is null then raise exception 'Falta o número na linha %',i; end if;
   insert into alvaras_anteriores(municipio_id,estabelecimento_id,numero,emitido,validade)
    values(p_municipio,e,j->>'numero',(j->>'emitido')::date,(j->>'validade')::date) on conflict do nothing;
  end if;
  get diagnostics afetados=row_count;
  n:=n+afetados;
 end loop;
 insert into importacoes(municipio_id,fonte,referencia,atualizados,concluida_em) values(p_municipio,'planilha',p_tipo,n,now());
 return n;
end $$;
revoke all on function public.importar_cadastro(uuid,text,jsonb) from public,anon;
grant execute on function public.importar_cadastro(uuid,text,jsonb) to authenticated;

-- Retornos ambíguos exigem o identificador do SIA.
create or replace function public.registrar_pagamentos(p_municipio uuid, p_linhas jsonb, p_arquivo text default null)
returns table (linha int, identificador text, resultado text, ok boolean)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare
  v_lote uuid; r record; l lancamentos; v_valor numeric; v_data date; n int := 0; tot numeric := 0; v_msg text;
begin
  if not tem_papel(p_municipio, '{admin,coordenacao}') then raise exception 'Só a coordenação registra pagamentos.'; end if;
  if jsonb_typeof(p_linhas) <> 'array' then raise exception 'Arquivo sem linhas.'; end if;
  insert into lotes_arrecadacao (municipio_id, tipo, arquivo, criado_por) values (p_municipio, 'retorno', p_arquivo, auth.uid())
  returning id into v_lote;

  for r in select x.value as j, x.ordinality::int as i from jsonb_array_elements(p_linhas) with ordinality x loop
    l := null;
    begin
      v_valor := nullif(r.j->>'valor_pago', '')::numeric;
      v_data := nullif(r.j->>'pago_em', '')::date;
    exception when others then
      return query select r.i, r.j->>'identificador', 'valor ou data em formato inválido', false;
      continue;
    end;
    if nullif(r.j->>'identificador', '') is not null then
      select * into l from lancamentos x where x.municipio_id = p_municipio and x.identificador = upper(trim(r.j->>'identificador')) for update;
    else
      if (select count(*) from lancamentos x join estabelecimentos e on e.id=x.estabelecimento_id
           where x.municipio_id=p_municipio and e.cnpj=normalizar_cnpj(r.j->>'cnpj')
           and x.exercicio=(r.j->>'exercicio')::int and x.codigo_receita=trim(r.j->>'codigo_receita')
           and x.situacao<>'cancelado')>1 then
        return query select r.i, null::text, 'Mais de um lançamento. Use o identificador.', false; continue;
      end if;
      select x.* into l from lancamentos x join estabelecimentos e on e.id = x.estabelecimento_id
       where x.municipio_id = p_municipio and e.cnpj = normalizar_cnpj(r.j->>'cnpj')
         and x.exercicio = (r.j->>'exercicio')::int and x.codigo_receita = trim(r.j->>'codigo_receita')
         and x.situacao in ('pendente', 'exportado')
       order by x.criado_em limit 1 for update of x;
    end if;
    if l.id is null then
      return query select r.i, r.j->>'identificador', 'lançamento não encontrado', false; continue;
    elsif l.situacao = 'pago' then
      return query select r.i, l.identificador, 'já estava pago', false; continue;
    elsif l.situacao = 'cancelado' then
      return query select r.i, l.identificador, 'lançamento cancelado', false; continue;
    end if;
    update lancamentos set situacao = 'pago', pago_em = coalesce(v_data, current_date), valor_pago = coalesce(v_valor, l.valor),
           documento_arrecadacao = coalesce(nullif(trim(r.j->>'documento'), ''), documento_arrecadacao), retorno_id = v_lote
     where id = l.id;
    n := n + 1; tot := tot + coalesce(v_valor, l.valor);
    v_msg := case when v_valor is not null and v_valor < l.valor
                  then 'pago com valor menor (' || to_char(v_valor, 'FM999G999G990D00') || ' de ' || to_char(l.valor, 'FM999G999G990D00') || ')'
                  else 'pago' end;
    return query select r.i, l.identificador, v_msg, true;
  end loop;
  update lotes_arrecadacao set quantidade = n, valor_total = tot where id = v_lote;
end $$;


-- migrations/20261217000009_servicos.sql
-- Serviços avulsos sem emissão automática de guia ou deferimento de licença.
create table if not exists public.servicos_sanitarios(
 id uuid primary key default gen_random_uuid(),
 municipio_id uuid not null references public.municipios,
 protocolo text not null, chave_hash text not null,
 cnpj text not null check(public.cnpj_valido(cnpj)),
 servico text not null, contato text not null, descricao text not null,
 situacao text not null default 'recebido' check(situacao in ('recebido','analise','concluido','indeferido')),
 resposta text, recebido_em timestamptz not null default now(), atualizado_em timestamptz,
 responsavel uuid references auth.users, unique(municipio_id,protocolo)
);
alter table public.servicos_sanitarios enable row level security;
drop policy if exists servicos_ler on public.servicos_sanitarios;
create policy servicos_ler on public.servicos_sanitarios for select to authenticated using(municipio_id in (select public.meus_municipios()));
revoke all on public.servicos_sanitarios from public,anon,authenticated;
grant select(id,municipio_id,protocolo,cnpj,servico,contato,descricao,situacao,resposta,recebido_em,atualizado_em,responsavel) on public.servicos_sanitarios to authenticated;
create or replace function public.portal_servico(p_municipio uuid,p_cnpj text,p_servico text,p_contato text,p_descricao text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare chave text:=gerar_codigo(12); ano int:=ano_local(); ref text;
begin
 if not exists(select 1 from municipios where id=p_municipio and portal_ativo and ativo and slug='cururupu')
 or not cnpj_valido(normalizar_cnpj(p_cnpj)) or p_servico not in ('controle','vistoria','segunda_via','projeto','certidao','cadastro','alteracao','baixa','veiculo')
 or length(trim(p_contato)) not between 5 and 180 or length(trim(p_descricao)) not between 5 and 1800 then raise exception 'Confira os dados do pedido.'; end if;
 ref:='S-'||ano||'-'||lpad(proximo_numero(p_municipio,'servico',ano)::text,6,'0');
 insert into servicos_sanitarios(municipio_id,protocolo,chave_hash,cnpj,servico,contato,descricao)
 values(p_municipio,ref,hash_codigo(chave),normalizar_cnpj(p_cnpj),p_servico,p_contato,p_descricao);
 return jsonb_build_object('protocolo',ref,'chave',chave);
end $$;
create or replace function public.consultar_servico(p_municipio uuid,p_protocolo text,p_chave text)
returns jsonb language sql stable security definer set search_path=public as $$
 select jsonb_build_object('situacao',situacao,'resposta',resposta,'servico',servico,'protocolo',protocolo)
 from servicos_sanitarios where municipio_id=p_municipio and protocolo=upper(trim(p_protocolo)) and chave_hash=hash_codigo(p_chave)
$$;
revoke all on function public.portal_servico(uuid,text,text,text,text),public.consultar_servico(uuid,text,text) from public,anon,authenticated;
grant execute on function public.portal_servico(uuid,text,text,text,text),public.consultar_servico(uuid,text,text) to service_role;
create or replace function public.atender_servico(p_municipio uuid,p_id uuid,p_situacao text,p_resposta text)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not tem_papel(p_municipio,'{admin,coordenacao}') or p_situacao not in ('analise','concluido','indeferido') or coalesce(length(trim(p_resposta)),0) not between 3 and 1500 then raise exception 'Confira a permissão, a decisão e a resposta.'; end if;
 update servicos_sanitarios set situacao=p_situacao,resposta=p_resposta,atualizado_em=now(),responsavel=auth.uid()
 where municipio_id=p_municipio and id=p_id and situacao in ('recebido','analise');
 if not found then raise exception 'Pedido indisponível ou já concluído.'; end if;
end $$;
revoke all on function public.atender_servico(uuid,uuid,text,text) from public,anon;
grant execute on function public.atender_servico(uuid,uuid,text,text) to authenticated;

-- migrations/20261217000010_avisos.sql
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

-- migrations/20261217000011_historico_taxas.sql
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

-- 20261219000012_processos
-- Nenhuma tarifa é ativada por esta migração.
alter table public.taxas add column if not exists modalidade_pedido text
 check(modalidade_pedido is null or modalidade_pedido in ('abertura','fiscalizacao','emissao') and tipo='evento' and aplica_a='estabelecimento' and calculo='fixo' and not em_unidade_fiscal);
alter table public.lancamentos add column if not exists solicitacao_id uuid references public.solicitacoes(id);
alter table public.lancamentos add column if not exists modalidade_pedido text check(modalidade_pedido is null or modalidade_pedido in ('abertura','fiscalizacao','emissao'));
-- A numeração de lotes é municipal, inclusive o identificador VS.
alter table public.lancamentos drop constraint if exists lancamentos_identificador_key;
create unique index if not exists lancamentos_ref_local on public.lancamentos(municipio_id,identificador);
create index if not exists lancamentos_pedido_idx on public.lancamentos(municipio_id,solicitacao_id);
create unique index if not exists lancamentos_ato_unico on public.lancamentos(solicitacao_id,modalidade_pedido)
 where modalidade_pedido in ('abertura','emissao') and situacao<>'cancelado';
create unique index if not exists abertura_inicial_unica on public.lancamentos(estabelecimento_id)
 where modalidade_pedido='abertura' and situacao<>'cancelado';

create or replace function public.lancar_pedido(p_municipio uuid,p_pedido uuid,p_taxas uuid[],p_motivo text,p_centavos bigint)
returns numeric language plpgsql security definer set search_path=public as $$
declare s solicitacoes; t taxas; m municipios; ano int:=ano_local(); total numeric:=0; n int:=0;
begin
 if not tem_papel(p_municipio,'{admin,coordenacao}') then raise exception 'Sem permissão.'; end if;
 select * into m from municipios where id=p_municipio and ativo;
 select * into s from solicitacoes where municipio_id=m.id and id=p_pedido for update;
 if not found or s.situacao not in ('em_analise','vistoria') or not exists
  (select 1 from estabelecimentos where municipio_id=m.id and id=s.estabelecimento_id)
 then raise exception 'Confira o município, o estabelecimento e a etapa do pedido.'; end if;
 if coalesce(cardinality(p_taxas),0) not between 1 and 100 or coalesce(length(trim(p_motivo)),0) not between 5 and 800
 then raise exception 'Selecione as taxas e justifique o enquadramento.'; end if;
 for t in select * from taxas where municipio_id=m.id and id=any(p_taxas) and ativa and modalidade_pedido is not null order by id for share loop
  if t.valor<=0 or nullif(trim(t.codigo_receita),'') is null or nullif(trim(t.base_legal),'') is null
  then raise exception 'Confira valor, fundamento e código de receita.'; end if;
  if t.modalidade_pedido='abertura' and s.tipo<>'inicial' then raise exception 'Abertura somente em pedido inicial.'; end if;
  if exists(select 1 from lancamentos l where l.municipio_id=m.id and l.estabelecimento_id=s.estabelecimento_id and l.situacao<>'cancelado'
   and ((l.exercicio=ano and l.taxa_id=t.id) or (l.solicitacao_id=s.id and l.taxa_id=t.id)
    or (t.modalidade_pedido='abertura' and l.modalidade_pedido='abertura')
    or (t.modalidade_pedido='emissao' and l.modalidade_pedido='emissao' and l.solicitacao_id=s.id)))
  then raise exception 'Taxa já lançada. Confira o histórico.'; end if;
  insert into lancamentos(municipio_id,solicitacao_id,modalidade_pedido,identificador,estabelecimento_id,exercicio,taxa_id,codigo,descricao,codigo_receita,base_legal,quantidade,unidade,valor,vencimento,origem,criado_por)
  values(m.id,s.id,t.modalidade_pedido,'VP'||upper(replace(gen_random_uuid()::text,'-','')),s.estabelecimento_id,ano,t.id,t.codigo,t.descricao,t.codigo_receita,t.base_legal,1,'R$',t.valor,current_date+m.vencimento_dias,'pedido',auth.uid());
  n:=n+1; total:=total+t.valor;
 end loop;
 if n<>cardinality(p_taxas) then raise exception 'Taxa inválida, repetida ou de outro município.'; end if;
 if (total*100)::bigint is distinct from p_centavos then raise exception 'O valor mudou. Atualize a página e confira as taxas.'; end if;
 insert into andamentos(municipio_id,solicitacao_id,autor_id,texto,publico)
 values(m.id,s.id,auth.uid(),'Lançamentos do pedido ('||n||'), R$ '||total||'. '||trim(p_motivo),false);
 return total;
end $$;

-- Emissão e decisão na mesma transação, com trava no processo.
create or replace function public.emitir_pedido(p_municipio uuid,p_pedido uuid,p_estabelecimento uuid,p_validade date,p_atividades text)
returns uuid language plpgsql security definer set search_path=public as $$
declare s solicitacoes; l uuid;
begin
 if not tem_papel(p_municipio,'{admin,coordenacao}') then raise exception 'Sem permissão.'; end if;
 select * into s from solicitacoes where id=p_pedido and municipio_id=p_municipio and estabelecimento_id=p_estabelecimento for update;
 if not found or s.situacao<>'em_analise' or not exists(select 1 from estabelecimentos where municipio_id=p_municipio and id=p_estabelecimento)
 then raise exception 'Retome a análise e confira o estabelecimento antes de emitir.'; end if;
 insert into licencas(municipio_id,estabelecimento_id,valida_ate,atividades)
 values(p_municipio,p_estabelecimento,p_validade,p_atividades) returning id into l;
 perform deferir_solicitacao(s.id,l);
 return l;
end $$;
revoke all on function public.lancar_pedido(uuid,uuid,uuid[],text,bigint),public.emitir_pedido(uuid,uuid,uuid,date,text) from public,anon;
grant execute on function public.lancar_pedido(uuid,uuid,uuid[],text,bigint),public.emitir_pedido(uuid,uuid,uuid,date,text) to authenticated;

do $$ begin
 if not exists(select from information_schema.columns where table_schema='public' and table_name='municipios' and column_name='servicos_ativos') then
  alter table public.municipios add column servicos_ativos boolean not null default false;
  update public.municipios set servicos_ativos=true where slug='cururupu';
 end if;
end $$;
create or replace function public.portal_servico(p_municipio uuid,p_cnpj text,p_servico text,p_contato text,p_descricao text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare chave text:=gerar_codigo(12); ano int:=ano_local(); ref text;
begin
 if not exists(select 1 from municipios where id=p_municipio and portal_ativo and ativo and servicos_ativos)
 or not cnpj_valido(normalizar_cnpj(p_cnpj)) or p_servico not in ('controle','vistoria','segunda_via','projeto','certidao','cadastro','alteracao','baixa','veiculo')
 or length(trim(p_contato)) not between 5 and 180 or length(trim(p_descricao)) not between 5 and 1800 then raise exception 'Confira os dados do pedido.'; end if;
 ref:='S-'||ano||'-'||lpad(proximo_numero(p_municipio,'servico',ano)::text,6,'0');
 insert into servicos_sanitarios(municipio_id,protocolo,chave_hash,cnpj,servico,contato,descricao)
 values(p_municipio,ref,hash_codigo(chave),normalizar_cnpj(p_cnpj),p_servico,p_contato,p_descricao);
 return jsonb_build_object('protocolo',ref,'chave',chave);
end $$;

-- O mesmo controle protege a decisão pela rotina anterior.
create or replace function public.conferir_decisao() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 if new.situacao='deferida' and old.situacao is distinct from 'deferida' then
  if old.situacao<>'em_analise' or not exists(select from licencas where id=new.licenca_id
    and municipio_id=new.municipio_id and estabelecimento_id=new.estabelecimento_id and situacao='vigente')
  then raise exception 'Confira a análise e a licença deste município.'; end if;
  if exists(select from documentos_requeridos(new.municipio_id,array_prepend(new.cnae_principal::text,new.cnaes_secundarios::text[]),new.risco,new.tipo) d
    where d.obrigatorio and not exists(select from anexos a where a.solicitacao_id=new.id and a.municipio_id=new.municipio_id and a.tipo=d.codigo))
  then raise exception 'Há documentos obrigatórios em falta.'; end if;
  if (select resultado from inspecoes where municipio_id=new.municipio_id and solicitacao_id=new.id order by realizada_em desc,criado_em desc limit 1)<>'satisfatorio'
  then raise exception 'Confira a vistoria de retorno.'; end if;
 end if;
 return new;
end $$;
drop trigger if exists conferir_decisao on public.solicitacoes;
create trigger conferir_decisao before update of situacao on public.solicitacoes for each row execute function public.conferir_decisao();

create or replace function public.conferir_vinculos_visa() returns trigger language plpgsql security definer set search_path=public as $$
begin
 if new.estabelecimento_id is not null and not exists(select from estabelecimentos where municipio_id=new.municipio_id and id=new.estabelecimento_id)
 then raise exception 'Estabelecimento fora do município.'; end if;
 if tg_table_name='inspecoes' then
  if new.solicitacao_id is not null and not exists(select from solicitacoes where municipio_id=new.municipio_id and id=new.solicitacao_id and estabelecimento_id=new.estabelecimento_id
   and situacao in ('recebida','em_analise','vistoria','pendente'))
  then raise exception 'A vistoria deve corresponder a um pedido aberto do estabelecimento.'; end if;
 end if;
 return new;
end $$;
do $$ declare t text; begin
 foreach t in array array['licencas','inspecoes','solicitacoes','autos','denuncias','lancamentos'] loop
 execute format('drop trigger if exists conferir_vinculos_visa on public.%I',t);
 execute format('create trigger conferir_vinculos_visa before insert or update of municipio_id,estabelecimento_id on public.%I for each row execute function public.conferir_vinculos_visa()',t);
 end loop;
end $$;
