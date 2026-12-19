import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { pg_trgm } from '@electric-sql/pglite/contrib/pg_trgm';
import { unaccent } from '@electric-sql/pglite/contrib/unaccent';
import { readFileSync, readdirSync } from 'node:fs';
import assert from 'node:assert/strict';

const db = new PGlite({ extensions: { pgcrypto, pg_trgm, unaccent } });
const executar = async (sql, nome = 'teste') => {
  try {
    return await db.exec(sql);
  } catch (e) {
    console.error(
      nome,
      e.message,
      e.detail,
      e.where,
      sql.slice(Math.max(0, Number(e.position) - 90), Number(e.position) + 140),
    );
    process.exit(1);
  }
};
await executar(`
create role anon;
create role authenticated;
create role service_role bypassrls;
create schema auth;
create schema extensions;
create schema storage;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$select current_setting('test.usuario',true)::uuid$$;
grant usage on schema auth to authenticated;
create table storage.buckets(id text primary key,name text,public boolean);
create table storage.objects(bucket_id text,name text);
create function storage.foldername(text) returns text[] language sql as $$select string_to_array($1,'/')$$;
`);
if (process.env.VISA_TEST_INSTALADOR==='1') {
 await executar(readFileSync('supabase/instalar-banco.sql','utf8'),'instalação completa');
 console.log('OK • instalação completa');
} else for (const f of readdirSync('supabase/migrations')
  .filter((f) => f.endsWith('.sql'))
  .sort()) {
  await executar(readFileSync('supabase/migrations/' + f, 'utf8'), f);
  console.log('OK', f);
}
const m = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  u = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
await executar(`
insert into auth.users values ('${u}');
insert into municipios (id,nome,slug,uf,codigo_receita) values ('${m}','Cururupu','cururupu','MA','9991');
insert into membros (municipio_id,user_id,papel,nome) values ('${m}','${u}','admin','Teste');
set test.usuario='${u}';`);
await executar("update municipios set servicos_ativos=true");
await executar(readFileSync('supabase/cururupu-taxas-lc367.sql', 'utf8'));
await executar('set role authenticated;');
const consulta = async (sql) => (await executar(sql))[0].rows;
assert.equal((await consulta('select * from municipios')).length, 1);
// Mesmo universo de empresas fictícias que a demonstração local.
const exemplos=JSON.parse(readFileSync('src/lib/exemplos.json','utf8'));
await executar('reset role');
for(const c of exemplos.cnaes){
 await executar(`insert into cnaes(codigo,descricao) values('${c}','Teste') on conflict do nothing;
 insert into estabelecimentos(municipio_id,cnae_principal,porte_visa) values('${m}','${c}','minimo')`);
}
await executar('set role authenticated');
const referencia=Number((await consulta(`select sum(valor)*100 as centavos from receita_estimada('${m}',2026)`))[0].centavos);
console.log('Exemplos LC 367/2014',referencia);
assert.equal(referencia,exemplos.centavos);
const pessoa = '11222333000181';
const lote = (tipo, rows) =>
  "select importar_cadastro('" + m + "','" + tipo + "','" + JSON.stringify(rows) + "'::jsonb) as n";
const empresa = { cnpj: pessoa, razao_social: 'Padaria de Teste', inscricao_municipal: '1234' };
assert.equal((await consulta(lote('empresas', [empresa])))[0].n, 1);
assert.equal((await consulta(lote('empresas', [empresa])))[0].n, 0);
const placa = 'ABC1D23';
const caminhao = { cnpj: pessoa, placa, tipo_carga: 'agua' };
const rejeitar = async (sql, erro) => assert.rejects(db.exec(sql), erro);
await rejeitar(lote('veiculos', [caminhao, { ...caminhao, placa: 'INVALIDA' }]), /Placa/);
assert.equal((await consulta('select * from veiculos')).length, 0);
assert.equal((await consulta(lote('veiculos', [caminhao, { ...caminhao, placa: 'XYZ9876' }])))[0].n, 2);
assert.equal(
  (
    await consulta(lote('alvaras', [{ cnpj: pessoa, numero: '7', emitido: '2020-01-02', validade: '2021-01-01' }]))
  )[0].n,
  1,
);
const [v, w] = await consulta('select * from veiculos order by placa');
const emitir =
  "insert into licencas(municipio_id,veiculo_id,valida_ate) values('" +
  m +
  "','" +
  v.id +
  "',current_date+365) returning codigo_verificacao";
await rejeitar(emitir, /vistoria/);
await executar(`insert into inspecoes(municipio_id,veiculo_id,resultado) values('${m}','${v.id}','satisfatorio')`);
const codigo = (await consulta(emitir))[0].codigo_verificacao;
assert.equal((await consulta("select * from verificar_alvara('" + codigo + "')"))[0].placa, placa);
await rejeitar(emitir, /Renovação/);
await executar("update taxas set codigo_receita='45' where codigo='XXI-36'");
const cobrar = (id) =>
  `select lancar_veiculo('${m}','${id}',(select id from taxas where codigo='XXI-36'),current_date+30) as ref`;
await rejeitar(cobrar(v.id), /unidade fiscal/);
await executar(`insert into unidades_fiscais(municipio_id,ano,valor,estimado) values('${m}',extract(year from current_date),2,false)
 on conflict(municipio_id,ano) do update set estimado=false,valor=2`);
const ref = (await consulta(cobrar(v.id)))[0].ref;
await rejeitar(cobrar(v.id), /já lançado/);
await executar(cobrar(w.id));
assert.equal(Number((await consulta('select valor from lancamentos limit 1'))[0].valor), 120);
await executar(`select exportar_lancamentos('${m}')`);
const pagar = (campos) =>
  `select * from registrar_pagamentos('${m}','[${JSON.stringify({ ...campos, valor_pago: 120, pago_em: '2026-12-17' })}]'::jsonb)`;
assert.equal(
  (await consulta(pagar({ cnpj: pessoa, exercicio: new Date().getFullYear(), codigo_receita: '45' })))[0].ok,
  false,
);
assert.equal((await consulta(pagar({ identificador: ref })))[0].ok, true);
assert.equal((await consulta(pagar({ identificador: ref })))[0].ok, false);
await executar('reset role; set role service_role');
const serv = (
  await consulta(
    `select portal_servico('${m}','${pessoa}','vistoria','contato de teste','Pedido de vistoria') as s`,
  )
)[0].s;
const acompanhar = (chave) => `select consultar_servico('${m}','${serv.protocolo}','${chave}') as s`;
assert.equal((await consulta(acompanhar('outra')))[0].s, null);
await executar('reset role; set role authenticated');
await executar(
  `select atender_servico('${m}',(select id from servicos_sanitarios),'analise','Recebido para análise')`,
);
await executar('reset role; set role service_role');
assert.equal((await consulta(acompanhar(serv.chave)))[0].s.situacao, 'analise');
await executar("reset role;update membros set papel='atendimento';set role authenticated;");
await rejeitar(cobrar(v.id), /permissão/);
await rejeitar(lote('empresas', [empresa]), /permissão/);
assert.equal((await consulta('select * from alvaras_anteriores')).length, 1);
console.log('OK • importação atômica, duplicatas, vistoria, emissão, QR, cobrança, retorno e perfis');
assert.ok((await consulta("select * from versoes_taxas where fim is not null")).length>0);
await executar("reset role;set role anon;");
await rejeitar( "select * from alvaras_anteriores",/permission denied/);
await rejeitar( acompanhar(serv.chave),/permission denied/);
await executar("reset role;");
await executar(readFileSync("supabase/aplicar-producao-20261217.sql","utf8"),"atualização");
console.log('OK • histórico, serviços, acesso público e reaplicação transacional');
await executar(readFileSync('supabase/aplicar-producao-20261219.sql','utf8'),'atualização 19');
const outra='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const proc='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const est=(await consulta(`select id from estabelecimentos where cnpj='${pessoa}'`))[0].id;
await executar(`
insert into municipios(id,nome,slug,uf,codigo_receita) values('${outra}','Segundo município','segundo','MA','9992');
insert into estabelecimentos(municipio_id,cnpj) values('${outra}','${pessoa}');
insert into solicitacoes(id,municipio_id,protocolo_ano,protocolo_numero,protocolo,tipo,estabelecimento_id,cnpj,razao_social,cnae_principal,solicitante_nome,risco)
values('${proc}','${m}',2026,1,'P-2026-00001','inicial','${est}','${pessoa}','Teste','${exemplos.cnaes[0]}','Teste','medio');
insert into taxas(municipio_id,codigo,descricao,base_legal,aplica_a,cobranca,valor,tipo,codigo_receita,modalidade_pedido)
 select m.id,k,k,'Lei de teste','estabelecimento','por_evento',10.12,'evento','90',k
 from municipios m cross join unnest(array['abertura','fiscalizacao','emissao']) k;
set role authenticated`);
const gerarPedido = (cidade,ids) => `select lancar_pedido('${cidade}','${proc}',array[${ids.map(id=>"'"+id+"'::uuid").join(',')}],'Enquadramento de teste',3036) as total`;
const ids=(await consulta("select id from taxas where modalidade_pedido is not null")).map(t=>t.id);
assert.equal(ids.length,3);
await rejeitar(gerarPedido(m,ids),/permissão/);
await executar("reset role; update membros set papel='admin'");
const alheia=(await consulta(`select id from taxas where municipio_id='${outra}' limit 1`))[0].id;
await executar("set role authenticated");
assert.equal((await consulta(`select * from estabelecimentos where municipio_id='${outra}'`)).length,0);
await rejeitar(gerarPedido(outra,ids),/permissão/);
const decidir=`select emitir_pedido('${m}','${proc}','${est}',current_date+365,null)`;
await rejeitar(decidir,/análise/);
const mover=(acao)=>executar(`select tramitar_solicitacao('${proc}','${acao}')`);
await mover('assumir');
await executar(`reset role;update solicitacoes set tipo='renovacao' where id='${proc}';set role authenticated`);
await rejeitar(gerarPedido(m,ids),/inicial/);
await executar(`reset role; update solicitacoes set tipo='inicial' where id='${proc}';set role authenticated`);
await rejeitar(gerarPedido(m,[...ids,alheia]),/outro município/);
assert.equal((await consulta("select id from lancamentos where origem='pedido'")).length,0);
await rejeitar(gerarPedido(m,ids).replace(',3036)',',999)'),/valor mudou/);
assert.equal(Number((await consulta(gerarPedido(m,ids)))[0].total),30.36);
await rejeitar(gerarPedido(m,ids),/já lançada/);
const pagamentos=(await consulta("select identificador,valor from lancamentos where origem='pedido'"))
  .map(l=>({identificador:l.identificador,valor_pago:l.valor,pago_em:new Date().toISOString().slice(0,10)}));
assert.equal((await consulta(`select * from registrar_pagamentos('${m}','${JSON.stringify(pagamentos)}'::jsonb,'retorno')`)).filter(x=>x.ok).length,3);
await mover('vistoria');
const vistoriar=(resultado)=>executar(`insert into inspecoes(municipio_id,estabelecimento_id,solicitacao_id,resultado,exigencias,fiscal_id)
 values('${m}','${est}','${proc}','${resultado}','Revisar limpeza','${u}')`);
await vistoriar('com_exigencias');
assert.equal((await consulta("select situacao from solicitacoes"))[0].situacao,'pendente');
await rejeitar(decidir,/análise/);
await mover('vistoria');
await vistoriar('satisfatorio');
await executar(`reset role;update documentos_exigidos set obrigatorio=true,ativo=true where municipio_id='${m}';set role authenticated`);
await rejeitar(decidir,/documentos/);
assert.equal((await consulta(`select id from licencas where estabelecimento_id='${est}'`)).length,0);
await executar(`reset role;
insert into anexos(municipio_id,solicitacao_id,tipo,nome,caminho)
 select '${m}','${proc}',codigo,'teste.pdf','${m}/solicitacoes/${proc}/'||codigo from documentos_exigidos where municipio_id='${m}';
set role authenticated`);
await executar(decidir);
await rejeitar(decidir,/análise/);
assert.equal((await consulta("select situacao from solicitacoes"))[0].situacao,'deferida');
console.log('OK • duas prefeituras, três taxas, rollback, exigência, retorno, emissão e decisão única');
await db.close();
