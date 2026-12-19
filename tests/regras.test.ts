import { sugerirTaxasMunicipais } from '../src/lib/sugerir-taxas';
import { fluxoPedido } from '../src/lib/fluxo';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { calcular, sugerir, tabela, projetar, perfis } from '../src/lib/simulacao';
import { lerPlanilha } from '../src/lib/planilhas';
import { somarData, placa, placaValida } from '../src/lib/veiculos';
import { Workbook } from 'exceljs';
test('Taxas só sugerem vínculo exato, único e sem duplicar fiscalização',()=>{
 const taxas=['abertura','fiscalizacao','emissao'].map((modalidade_pedido,i)=>({id:String(i),modalidade_pedido,cnaes:['4721102','1091102']}));
 assert.deepEqual(sugerirTaxasMunicipais(taxas,['4721102','1091102'],true).ids,['0','1','2']);
 assert.deepEqual(sugerirTaxasMunicipais([...taxas,{...taxas[2],id:'3'}],['4721102'],false).ids,['1']);
 assert.deepEqual(sugerirTaxasMunicipais(taxas,['9999999'],true).ids,[]);
});
test('Catálogo e cenários não duplicam taxas', () => {
  assert.equal(new Set(tabela.map((t) => t.codigo)).size, 275);
  assert.equal(new Set(tabela.map((t) => t.grupo)).size, 7);
  for (const c of Object.keys(perfis))
    for (const fase of ['abertura', 'renovacao'] as const) {
      const { linhas } = sugerir([c, c], fase);
      assert.ok(calcular(linhas).total > 0);
      assert.deepEqual(linhas, sugerir([c], fase).linhas);
    }
  const { linhas } = sugerir(['4721102'], 'abertura');
  assert.equal(calcular([...linhas, { codigo: '217.07', quantidade: 1 }]).total, 31398);
  assert.equal(calcular(sugerir(['4721102'], 'renovacao').linhas).total, 24026);
  assert.equal(calcular(sugerir(['4721102', '4722901'], 'renovacao').linhas).total, 47233);
  assert.equal(calcular(linhas, true).total, 0);
  assert.throws(() => calcular([...linhas, ...linhas]));
  assert.throws(() => calcular([...linhas, { codigo: '171.01', quantidade: 1 }]));
});
test('Faixas, isenção e arredondamento em centavos', () => {
  const valor = (codigo: string, quantidade: number) => calcular([{ codigo, quantidade }]).total;
  assert.equal(valor('194.31', 1240), 20650960);
  assert.equal(valor('197.14.2', 200), 8200);
  assert.equal(valor('197.14.2', 1.5), 62);
  assert.equal(valor('197.02', 40), 0);
  assert.throws(() => valor('197.02', 41));
  for (const c of ['210.04', '189.1', '189.2', '193.01', 'desconhecido']) assert.throws(() => valor(c, 1));
  for (const qtd of [-1, 0, 0.1, Infinity, NaN]) assert.throws(() => valor('194.31', qtd));
});
test('Projeção explicita exclusões e pendências', () => {
  const e = {
    id: 'abc',
    nome: 'Exemplo',
    cnaes: ['4721102'],
    porte: 'ME',
    risco: 'medio',
    situacao: 'sem_alvara',
    competencia: 'municipio',
  };
  const r = projetar([
    e,
    { ...e, porte: 'MEI' },
    { ...e, competencia: 'estado' },
    { ...e, cnaes: ['123'] },
    { ...e, risco: 'baixo' },
    { ...e, situacao: 'encerrado' },
  ]);
  assert.equal(r[0].regularizacao, 24845);
  assert.ok(r.slice(1).every((i) => i.anual === null && i.motivo));
});
test('Placas e validade no fim do mês', () => {
  assert.ok(placaValida(placa('abc-1d23')));
  assert.ok(!placaValida('1234567'));
  assert.equal(somarData('2024-02-29', 12), '2025-02-28');
});
test('Planilhas CSV e Excel, cabeçalho, CNPJ, aspas e datas', async () => {
  const empresa = new File(['cnpj;razão social\n11.222.333/0001-81;"Loja; Centro"'], 'a.csv');
  assert.equal((await lerPlanilha(empresa, 'empresas'))[0].razao_social, 'Loja; Centro');
  const ruim = new File(['cnpj,numero,emitido,validade\n11222333000181,1,2026-02-30,2027-01-01'], 'b.csv');
  await assert.rejects(lerPlanilha(ruim, 'alvaras'), /Linha 2/);
  const w = new Workbook();
  w.addWorksheet('Frota').addRows([
    ['cnpj', 'placa', 'tipo_carga'],
    ['11222333000181', 'abc1234', 'agua'],
  ]);
  const x = new File([await w.xlsx.writeBuffer()], 'frota.xlsx');
  assert.equal((await lerPlanilha(x, 'veiculos'))[0].placa, 'ABC1234');
});

test('Orientação acompanha as etapas e distingue saldo, documentos e retorno', () => {
  assert.equal(fluxoPedido('recebida',0,undefined,false)[0],0);
  assert.equal(fluxoPedido('pendente',0,undefined,false)[0],1);
  assert.equal(fluxoPedido('em_analise',1,undefined,false)[0],1);
  assert.equal(fluxoPedido('em_analise',0,undefined,true)[0],2);
  assert.equal(fluxoPedido('vistoria',0,undefined,false)[0],3);
  assert.equal(fluxoPedido('em_analise',0,'interditado',false)[0],3);
  assert.equal(fluxoPedido('em_analise',0,'satisfatorio',false)[0],4);
  for (const estado of ['cancelada','indeferida','deferida']) assert.equal(fluxoPedido(estado,1,'fechado',true)[0],5);
});
