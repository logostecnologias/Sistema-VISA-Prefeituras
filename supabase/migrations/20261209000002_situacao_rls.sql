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
