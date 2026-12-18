-- =====================================================================
-- Rodar UMA vez no SQL Editor do Supabase.
-- Dá datas de emissão realistas aos alvarás FICTÍCIOS do município
-- Cururupu, dados de TESTE (emissão = validade − prazo do alvará, nunca no futuro),
-- renumera por ano na ordem de emissão e refaz a cadeia de hash.
-- Só roda se TODOS os alvarás de Cururupu forem de teste; senão não altera nada.
-- =====================================================================
begin;

do $$
declare
  m      uuid;
  r      record;
  ant    text;
  v_ano  int;
  v_num  int;
  v_hash text;
begin
  select id into m from public.municipios where slug = 'cururupu';
  if m is null then
    raise exception 'Cururupu não encontrado; nada foi alterado.';
  end if;
  if exists (select 1 from public.licencas l left join public.estabelecimentos e on e.id = l.estabelecimento_id
              where l.municipio_id = m and coalesce(e.cnpj, '') not like '98%') then
    raise exception 'Cururupu já tem alvarás reais; nada foi alterado.';
  end if;

  -- novas datas: validade menos o prazo do município, em horário de expediente
  create temp table _alv on commit drop as
  select l.id, l.estabelecimento_id, l.veiculo_id, l.valida_ate, l.situacao, l.motivo_cancelamento,
         l.atividades, l.codigo_verificacao, l.emitida_por,
         least(
           ((l.valida_ate - make_interval(months => mu.validade_alvara_meses))::date
              + time '08:00' + make_interval(mins => (random() * 540)::int)) at time zone 'America/Sao_Paulo',
           now() - interval '1 hour'
         ) as emitida_em
    from public.licencas l
    join public.municipios mu on mu.id = l.municipio_id
   where l.municipio_id = m;

  -- empresa não pode ter alvará antes de abrir: recua a abertura quando preciso
  update public.estabelecimentos e
     set data_abertura = (a.emitida_em at time zone 'America/Sao_Paulo')::date - 90
    from _alv a
   where a.estabelecimento_id = e.id
     and e.data_abertura > (a.emitida_em at time zone 'America/Sao_Paulo')::date;

  -- alvarás são imutáveis pelas regras do sistema; libera só durante esta correção
  alter table public.licencas disable trigger user;

  delete from public.licencas where municipio_id = m;

  ant := null;
  for r in select * from _alv order by emitida_em loop
    v_ano := extract(year from r.emitida_em at time zone 'America/Sao_Paulo')::int;
    select coalesce(max(numero), 0) + 1 into v_num
      from public.licencas where municipio_id = m and ano = v_ano;
    v_hash := public.hash_licenca(ant, m, v_ano, v_num, r.estabelecimento_id, r.veiculo_id,
                                  r.emitida_em, r.valida_ate, r.codigo_verificacao);
    insert into public.licencas (id, municipio_id, estabelecimento_id, veiculo_id, numero, ano, emitida_em,
                                 valida_ate, situacao, motivo_cancelamento, atividades, codigo_verificacao,
                                 hash, hash_anterior, emitida_por)
    values (r.id, m, r.estabelecimento_id, r.veiculo_id, v_num, v_ano, r.emitida_em,
            r.valida_ate, r.situacao, r.motivo_cancelamento, r.atividades, r.codigo_verificacao,
            v_hash, ant, r.emitida_por);
    ant := v_hash;
  end loop;

  alter table public.licencas enable trigger user;
end $$;

commit;

-- Conferência: deve mostrar os alvarás por ano e "cadeia_integra = true"
select l.ano, count(*) as alvaras, min(l.emitida_em)::date as primeira_emissao, max(l.emitida_em)::date as ultima_emissao,
       bool_and(ok) as cadeia_integra
  from (
    select l.*,
           l.hash = public.hash_licenca(l.hash_anterior, l.municipio_id, l.ano, l.numero, l.estabelecimento_id,
                                        l.veiculo_id, l.emitida_em, l.valida_ate, l.codigo_verificacao)
           and l.hash_anterior is not distinct from lag(l.hash) over (order by l.seq) as ok
      from public.licencas l
     where l.municipio_id = (select id from public.municipios where slug = 'cururupu')
  ) l
 group by l.ano
 order by l.ano;
