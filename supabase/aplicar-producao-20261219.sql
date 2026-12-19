begin;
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

commit;
