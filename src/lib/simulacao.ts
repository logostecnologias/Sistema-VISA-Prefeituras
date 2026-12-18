import catalogo from './minuta-cururupu.json';

export const versao = 'Cururupu • minuta de 2026 • sem vigência';
export const grupos = [
  'Todos os grupos',
  'Abertura',
  'Renovação',
  'Fiscalização',
  'Controle especial',
  'Transporte',
  'Alvarás e vistorias',
  'Cadastro e certidões',
];
export const tabela = catalogo;
export const itens = new Map(tabela.map((t) => [t.codigo, t]));
export type Linha = { codigo: string; quantidade: number };
export type Empresa = {
  id: string;
  nome: string;
  cnaes: string[];
  porte: string;
  situacao: string;
  risco: string;
  competencia: string;
  pendencias?: string[];
};
// Sugestões para homologação. Uma descrição não basta para inferir o porte ou a classe.
export const perfis: Record<string, [string, string, string, string]> = {
  '4721102': ['Padaria de revenda', '171', '171.01', '177.16'],
  '1091102': ['Padaria com produção própria', '171', '171.01', '177.16'],
  '4771701': ['Drogaria sem manipulação', '154', '154.01', '187.03'],
  '4771703': ['Farmácia homeopática', '154', '154.01', '187.02'],
  '4722901': ['Açougue • classe C', '172', '172.01', '177.01'],
  '4722902': ['Peixaria • classe C', '172', '172.01', '177.18'],
  '5611203': ['Lanchonete', '170', '170.01', '177.13'],
  '5611201': ['Restaurante • classe B', '168', '168.01', '177.21'],
  '4711302': ['Supermercado médio', '168', '168.01', '177.14'],
  '4711301': ['Hipermercado • classe A', '167.01', '167.02', '177.27'],
  '4712100': ['Mercearia pequena', '170', '170.01', '177.15'],
  '5611204': ['Bar • classe C', '172', '172.01', '178.06'],
  '5611205': ['Bar • classe C', '172', '172.01', '178.06'],
  '4724500': ['Hortifrúti • quitanda', '170', '170.01', '178.10'],
  '3250706': ['Oficina de prótese dentária', '157', '157.01', '191.20'],
  '9312300': ['Grande clube social', '169', '169.01', '194.40'],
  '9602501': ['Salão de beleza', '', '', '194.30'],
  '9602502': ['Estética facial', '', '', '194.16'],
  '9313100': ['Academia', '', '', '194.02'],
  '9609205': ['Sauna', '', '', '193.02'],
  '4774100': ['Ótica', '', '', '191.16'],
  '8630504': ['Consultório odontológico', '', '', '191.08'],
  '8630503': ['Consultório médico', '', '', '191.06'],
  '8511200': ['Creche', '', '', '192.08'],
  '8512100': ['Pré-escola', '', '', '192.09'],
  '8513900': ['Escola', '', '', '192.10'],
  '5620103': ['Cantina escolar', '', '', '177.03'],
  '5620102': ['Buffet', '', '', '177.21'],
};
export type Fase = 'abertura' | 'renovacao' | 'servicos';
export function sugerir(cnaes: string[], fase: Fase, grande = false) {
  const codigos = new Set<string>();
  const pendentes: string[] = [];
  if (fase !== 'servicos')
    [...new Set(cnaes)].forEach((c, i) => {
      const p = perfis[c];
      if (!p) {
        pendentes.push(c);
        return;
      }
      const maior = grande && ['5611201', '4711302'].includes(c);
      const licenca = maior ? (fase === 'abertura' ? '167.01' : '167.02') : p[fase === 'abertura' ? 1 : 2];
      if (i === 0) {
        if (licenca) codigos.add(licenca);
        else pendentes.push('Licença de ' + c);
      }
      codigos.add(maior ? (c === '5611201' ? '177.28' : '177.27') : p[3]);
    });
  return { linhas: [...codigos].map((codigo) => ({ codigo, quantidade: 1 })), pendentes };
}

export function impedimento(e: Empresa) {
  if (e.competencia !== 'municipio' || e.situacao === 'estadual') return 'Competência estadual';
  if (e.situacao === 'encerrado') return 'Cadastro encerrado';
  if (!['alto', 'medio'].includes(e.risco) || e.situacao === 'nao_sujeito')
    return 'Dispensa ou atividade não sujeita';
  if (e.porte.toUpperCase() === 'MEI') return 'MEI • revisar isenção';
  return '';
}

export function calcular(linhas: Linha[], isento = false) {
  const usados = new Set<string>();
  const memoria = linhas.map(({ codigo, quantidade }) => {
    const t = itens.get(codigo);
    if (!t || t.regra === 'revisar') throw new Error('Referência em revisão');
    if (usados.has(codigo)) throw new Error('Item duplicado');
    usados.add(codigo);
    const q = Math.round(quantidade * 100);
    if (
      !Number.isFinite(q) ||
      q <= 0 ||
      q > 100000000 ||
      Math.abs(q - quantidade * 100) > 0.000001 ||
      (t.unidade !== 'm²' && q % 100 !== 0) ||
      (t.grupo <= 3 && t.unidade !== 'cômodo' && q !== 100)
    )
      throw new Error('Quantidade inválida');
    if (codigo === '197.02' && quantidade > 40) throw new Error('A isenção se limita a 40 m²');
    return { ...t, quantidade, total: isento ? 0 : Math.floor((q * t.centavos + 50) / 100) };
  });
  if (memoria.filter((t) => t.grupo <= 2).length > 1) throw new Error('Escolha uma única licença por cenário');
  return { memoria, total: memoria.reduce((s, t) => s + t.total, 0) };
}

export function projetar(empresas: Empresa[]) {
  return empresas.map((e) => {
    const bloqueio = impedimento(e);
    const fase = e.situacao === 'sem_alvara' || e.situacao === 'provisorio' ? 'abertura' : 'renovacao';
    const inicial = sugerir(e.cnaes, fase);
    const anual = sugerir(e.cnaes, 'renovacao');
    const pendentes = [...new Set([...(e.pendencias ?? []), ...inicial.pendentes, ...anual.pendentes])];
    const motivo =
      bloqueio ||
      (!e.cnaes.length ? 'Sem CNAE mapeado' : pendentes.length ? 'Revisar ' + pendentes.join(', ') : '');
    const irregular = ['sem_alvara', 'vencido', 'provisorio'].includes(e.situacao);
    return {
      ...e,
      motivo,
      irregular,
      codigos: motivo ? '' : anual.linhas.map((i) => i.codigo).join(' + '),
      anual: motivo ? null : calcular(anual.linhas).total,
      regularizacao: motivo || !irregular ? null : calcular(inicial.linhas).total,
    };
  });
}
