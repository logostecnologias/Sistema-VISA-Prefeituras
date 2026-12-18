-- =====================================================================
-- Remove os dados FICTÍCIOS de teste de Cururupu (gerados em 11/12/2026):
-- empresas com CNPJ de raiz 98, seus alvarás, inspeções, autos e denúncias,
-- os veículos de teste e o registro de importação "TESTE".
-- Rode ANTES de emitir alvarás reais em Cururupu: alvarás reais emitidos
-- depois dos de teste encadeiam o hash neles e a cadeia ficaria quebrada.
-- =====================================================================
begin;

do $$
declare m uuid;
begin
  select id into m from public.municipios where slug = 'cururupu';
  if m is null then raise exception 'Cururupu não encontrado; nada foi alterado.'; end if;

  if exists (select 1 from public.licencas l
               left join public.estabelecimentos e on e.id = l.estabelecimento_id
               left join public.veiculos v on v.id = l.veiculo_id
              where l.municipio_id = m and coalesce(e.cnpj, '') not like '98%' and coalesce(v.placa, '') not like 'TS%') then
    raise exception 'Cururupu já tem alvarás reais; remova os de teste com cuidado, à mão.';
  end if;

  create temp table _est on commit drop as
    select id from public.estabelecimentos where municipio_id = m and cnpj like '98%';

  alter table public.licencas disable trigger user;
  delete from public.licencas l where l.municipio_id = m
     and (l.estabelecimento_id in (select id from _est)
          or l.veiculo_id in (select id from public.veiculos where municipio_id = m and placa like 'TS%'));
  alter table public.licencas enable trigger user;

  delete from public.autos      where municipio_id = m and estabelecimento_id in (select id from _est);
  delete from public.inspecoes  where municipio_id = m and estabelecimento_id in (select id from _est);
  delete from public.denuncias  where municipio_id = m and (estabelecimento_id in (select id from _est) or descricao like '[TESTE]%');
  delete from public.veiculos   where municipio_id = m and placa like 'TS%' and criado_em::date = date '2026-12-11';
  delete from public.estabelecimentos where id in (select id from _est);
  delete from public.importacoes where municipio_id = m and referencia = 'TESTE';
end $$;

commit;

-- Conferência: tudo deve dar 0
select (select count(*) from public.estabelecimentos e join public.municipios m on m.id = e.municipio_id where m.slug = 'cururupu' and e.cnpj like '98%') as empresas_teste,
       (select count(*) from public.licencas l join public.municipios m on m.id = l.municipio_id where m.slug = 'cururupu') as alvaras,
       (select count(*) from public.veiculos v join public.municipios m on m.id = v.municipio_id where m.slug = 'cururupu' and v.placa like 'TS%') as veiculos_teste;
