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

