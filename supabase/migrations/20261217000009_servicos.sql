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
