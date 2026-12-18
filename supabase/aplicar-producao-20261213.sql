-- =====================================================================
-- APLICAR EM PRODUÇÃO (12/12/2026): cole tudo no SQL Editor do Supabase e clique em Run.
--   Migration 20261213000007: portal do empresário (pedidos de licença, autodeclaração,
--   licença provisória), denúncias com protocolo, roteiros de inspeção, autos com
--   numeração e prazos, lançamentos e troca de arquivos com o sistema de arrecadação (SIA).
-- Pré-requisito: o arquivo aplicar-producao-20261212.sql já rodado.
-- Roda numa transação: se der qualquer erro, nada é aplicado.
-- No fim aparece um resumo para conferir.
-- =====================================================================
begin;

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

commit;

-- Resumo
select m.nome,
       m.portal_ativo,
       m.provisoria_medio_risco,
       (select count(*) from public.documentos_exigidos d where d.municipio_id = m.id)  as documentos_exigidos,
       (select count(*) from public.roteiros r where r.municipio_id = m.id or r.municipio_id is null) as roteiros,
       (select count(*) from public.denuncias d where d.municipio_id = m.id)            as denuncias,
       (select count(*) from public.taxas t where t.municipio_id = m.id and t.ativa and t.codigo_receita is null) as taxas_sem_codigo_sia
  from public.municipios m
 order by m.nome;
