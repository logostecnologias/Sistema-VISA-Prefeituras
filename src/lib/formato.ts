import type { Porte, Risco, Situacao } from './tipos';

export const cnpj = (c?: string | null) =>
  c && c.length === 14 ? `${c.slice(0, 2)}.${c.slice(2, 5)}.${c.slice(5, 8)}/${c.slice(8, 12)}-${c.slice(12)}` : c ?? '';

export const cnae = (c?: string | null) => (c && c.length === 7 ? `${c.slice(0, 4)}-${c.slice(4, 5)}/${c.slice(5)}` : c ?? '');

export const data = (d?: string | null) => {
  if (!d) return '';
  const [a, m, dia] = d.slice(0, 10).split('-');
  return `${dia}/${m}/${a}`;
};

export const reais = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
export const numero = (v: number) => v.toLocaleString('pt-BR');

export const nomeDe = (e: { nome_fantasia: string | null; razao_social: string | null; cnpj?: string | null }) =>
  e.nome_fantasia || e.razao_social || cnpj(e.cnpj) || 'Sem nome';

export const endereco = (e: { logradouro: string | null; numero: string | null; bairro: string | null }) =>
  [e.logradouro && [e.logradouro, e.numero].filter(Boolean).join(', '), e.bairro].filter(Boolean).join(' — ');

export const SITUACAO: Record<Situacao, { rotulo: string; frase: string }> = {
  em_dia: { rotulo: 'Em dia', frase: 'Alvará vigente' },
  vencendo: { rotulo: 'Vencendo', frase: 'Alvará perto de vencer' },
  vencido: { rotulo: 'Vencido', frase: 'Alvará vencido' },
  sem_alvara: { rotulo: 'Sem alvará', frase: 'Nunca teve alvará' },
  provisorio: { rotulo: 'Provisório', frase: 'Licença provisória por autodeclaração, aguardando vistoria' },
  encerrado: { rotulo: 'Encerrado', frase: 'CNPJ não está ativo na Receita' },
  estadual: { rotulo: 'Estadual', frase: 'Licenciado pela SUVISA/SES-MA (competência estadual)' },
  nao_sujeito: { rotulo: 'Não sujeito', frase: 'Atividade não exige alvará sanitário' },
};

export const RISCO: Record<Risco, string> = {
  alto: 'Risco alto',
  medio: 'Risco médio',
  baixo: 'Risco baixo',
  nao_sujeito: 'Não sujeito',
};

export const PORTE: Record<Porte, string> = {
  minimo: 'Mínimo', pequeno: 'Pequeno', medio: 'Médio', grande: 'Grande', excepcional: 'Excepcional',
};

/** Linha devolvida por taxas_devidas(): quantidade na unidade (UFIM ou R$) e valor em reais. */
export type TaxaDevida = {
  taxa_id: string; tipo: string; codigo: string; descricao: string; base_legal: string | null;
  tabela: string | null; item: string | null; porte: string; quantidade: number; unidade: string; valor: number;
};

export const SITUACAO_RECEITA: Record<string, string> = {
  '01': 'Nula', '02': 'Ativa', '03': 'Suspensa', '04': 'Inapta', '08': 'Baixada',
};

export const RESULTADO_INSPECAO: Record<string, string> = {
  satisfatorio: 'Satisfatório',
  com_exigencias: 'Com exigências',
  interditado: 'Interditado',
  nao_localizado: 'Não localizado',
  fechado: 'Fechado no momento',
};

export const diasAte = (d: string) => Math.round((new Date(d + 'T12:00:00').getTime() - Date.now()) / 86400000);

/** CNPJ numérico ou alfanumérico, só letras maiúsculas e dígitos. */
export const normalizarCnpj = (c?: string | null) => (c ?? '').toUpperCase().replace(/[^0-9A-Z]/g, '');

export const dataHora = (d?: string | null) =>
  d ? new Intl.DateTimeFormat('pt-BR', { dateStyle: 'short', timeStyle: 'short', timeZone: 'America/Sao_Paulo' }).format(new Date(d)) : '';

export const SITUACAO_PEDIDO: Record<string, string> = {
  recebida: 'Recebido', em_analise: 'Em análise', pendente: 'Aguardando o requerente', vistoria: 'Aguardando vistoria',
  deferida: 'Deferido', indeferida: 'Indeferido', cancelada: 'Cancelado',
};
export const TIPO_PEDIDO: Record<string, string> = { inicial: 'Primeira licença', renovacao: 'Renovação', alteracao: 'Alteração' };
export const ORIGEM_PEDIDO: Record<string, string> = { portal: 'Portal', balcao: 'Balcão', redesim: 'Empresa Fácil/REDESIM' };

export const SITUACAO_DENUNCIA: Record<string, string> = {
  aberta: 'Aberta', apurando: 'Em apuração', procedente: 'Procedente', improcedente: 'Improcedente', arquivada: 'Arquivada',
};
export const CATEGORIA_DENUNCIA: Record<string, string> = {
  alimentos: 'Alimentos estragados, vencidos ou mal conservados',
  higiene: 'Falta de higiene no estabelecimento',
  agua: 'Água imprópria ou caixa d’água suja',
  saude: 'Serviço de saúde ou de beleza (clínica, salão, tatuagem)',
  medicamentos: 'Medicamentos ou produtos de saúde',
  vetores: 'Ratos, baratas, mosquitos ou outros animais',
  residuos: 'Lixo, esgoto ou resíduos',
  outros: 'Outro problema',
};
export const ORIGEM_DENUNCIA: Record<string, string> = {
  portal: 'Portal', balcao: 'Balcão', telefone: 'Telefone', ouvidoria: 'Ouvidoria', oficio: 'Ofício',
};

export const TIPO_AUTO: Record<string, { rotulo: string; titulo: string }> = {
  notificacao: { rotulo: 'Notificação', titulo: 'Termo de Notificação' },
  infracao: { rotulo: 'Auto de infração', titulo: 'Auto de Infração Sanitária' },
  interdicao: { rotulo: 'Interdição', titulo: 'Termo de Interdição' },
  apreensao: { rotulo: 'Apreensão', titulo: 'Termo de Apreensão e Inutilização' },
};
export const SITUACAO_AUTO: Record<string, string> = {
  em_aberto: 'Em aberto', cumprido: 'Cumprido', descumprido: 'Descumprido', defesa: 'Defesa apresentada',
  penalidade: 'Penalidade aplicada', arquivado: 'Arquivado', cancelado: 'Cancelado',
};

export const SITUACAO_LANCAMENTO: Record<string, string> = {
  pendente: 'A exportar', exportado: 'Enviado ao SIA', pago: 'Pago', cancelado: 'Cancelado',
};
