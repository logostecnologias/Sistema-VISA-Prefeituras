import { parse } from 'csv-parse/sync';
import { cnpjValido } from './cnpj';
import { placa, placaValida, renavamValido, cargas } from './veiculos';

export const modelos: Record<string, string[]> = {
  empresas: [
    'cnpj',
    'razao_social',
    'nome_fantasia',
    'cnae',
    'inscricao_municipal',
    'logradouro',
    'numero',
    'bairro',
  ],
  veiculos: ['cnpj', 'placa', 'renavam', 'tipo_carga', 'descricao', 'refrigerado'],
  alvaras: ['cnpj', 'numero', 'emitido', 'validade'],
};
export function lerCsv(bytes: Uint8Array): string[][] {
  let s = new TextDecoder().decode(bytes);
  if (s.includes('�')) s = new TextDecoder('windows-1252').decode(bytes);
  const cab = s.split(/\r?\n/, 1)[0];
  return parse(s, { delimiter: cab.includes(';') ? ';' : ',', trim: true, skip_empty_lines: true, bom: true });
}
function dia(s: string) {
  const d = s.replace(/^(\d\d)\/(\d\d)\/(\d{4})$/, '$3-$2-$1');
  if (
    !/^\d{4}-\d\d-\d\d$/.test(d) ||
    !Number.isFinite(Date.parse(d)) ||
    new Date(d).toISOString().slice(0, 10) !== d
  )
    return '';
  return d;
}
export async function lerPlanilha(arq: File, tipo: string) {
  if (!Object.hasOwn(modelos, tipo) || !arq.size || arq.size > 5 * 1024 * 1024)
    throw new Error('Use um arquivo CSV ou XLSX de até 5 MB.');
  const bytes = await arq.arrayBuffer();
  let tabela: string[][] = [];
  if (/\.xlsx$/i.test(arq.name)) {
    const { default: ExcelJS } = await import('exceljs');
    const livro = new ExcelJS.Workbook();
    await livro.xlsx.load(bytes);
    const aba = livro.worksheets[0];
    if (!aba || aba.rowCount > 5001 || aba.columnCount > 100)
      throw new Error('Confira a primeira aba. Limite de 5.000 linhas de dados e 100 colunas.');
    aba.eachRow((linha) => {
      const valores = Array.from({ length: aba.columnCount }, (_, i) => {
        const cel = linha.getCell(i + 1);
        if (cel.formula) throw new Error('Substitua as fórmulas por valores.');
        return cel.value instanceof Date ? cel.value.toISOString().slice(0, 10) : cel.text.trim();
      });
      if (valores.some(Boolean)) tabela.push(valores);
    });
  } else if (/\.csv$/i.test(arq.name)) tabela = lerCsv(new Uint8Array(bytes));
  else throw new Error('Escolha CSV ou XLSX.');
  if (tabela.length < 2 || tabela.length > 5001) throw new Error('Use de 1 a 5.000 linhas de dados.');
  const cab = tabela.shift()!.map((c) =>
    c
      .trim()
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .toLowerCase()
      .replace(/\W+/g, '_'),
  );
  const chaves = new Set<string>();
  const campos = modelos[tipo];
  if (!cab.includes('cnpj') || new Set(cab.filter(Boolean)).size !== cab.filter(Boolean).length)
    throw new Error('Confira o cabeçalho. Informe CNPJ e evite colunas duplicadas.');
  return tabela.map((linha, i) => {
    const r: Record<string, string> = Object.fromEntries(
      campos.map((k) => [k, linha[cab.indexOf(k)]?.trim() || '']),
    );
    const erro = (mensagem: string) => {
      throw new Error('Linha ' + (i + 2) + ' • ' + mensagem);
    };
    if (Object.values(r).some((v) => v.length > 250)) erro('Campo com mais de 250 caracteres.');
    r.cnpj = r.cnpj.toUpperCase().replace(/[.\/\s-]/g, '');
    if (!cnpjValido(r.cnpj)) erro('CNPJ inválido. Preserve os zeros à esquerda.');
    let chave = r.cnpj;
    if (tipo === 'empresas') {
      if (!r.razao_social) erro('Informe a razão social.');
      r.cnae = r.cnae.replace(/[.\/ -]/g, '');
      if (r.cnae && !/^\d{7}$/.test(r.cnae)) erro('CNAE inválido.');
    } else if (tipo === 'veiculos') {
      r.placa = placa(r.placa);
      chave = r.placa;
      if (!placaValida(r.placa) || !Object.hasOwn(cargas, r.tipo_carga)) erro('Placa ou tipo de carga inválido.');
      if (r.renavam && !renavamValido(r.renavam)) erro('Renavam inválido.');
      if (!/^(sim|n[aã]o|true|false|1|0)?$/i.test(r.refrigerado)) erro('Refrigeração deve ser sim ou não.');
      r.refrigerado = /^(sim|true|1)$/i.test(r.refrigerado) ? 'true' : 'false';
    } else {
      r.emitido = dia(r.emitido);
      r.validade = dia(r.validade);
      if (!r.numero || !r.emitido || !r.validade || r.emitido > r.validade)
        erro('Confira número, emissão e validade.');
      chave += '|' + r.numero + '|' + r.emitido;
    }
    if (chaves.has(chave)) erro('Registro duplicado no arquivo.');
    chaves.add(chave);
    return r;
  });
}
