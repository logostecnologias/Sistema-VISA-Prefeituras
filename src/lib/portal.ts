import type { Risco } from './tipos';

export type Atividade = {
  codigo: string; descricao: string; risco: Risco; competencia: 'municipio' | 'estado'; anexo: string | null;
  perguntas: { numero: number; pergunta: string }[];
};

export type DocumentoRequerido = { codigo: string; descricao: string; ajuda: string | null; obrigatorio: boolean };

export type ConsultaCnpj =
  | { erro: string }
  | {
      cnpj: string;
      cadastro: null | {
        razao_social: string | null; nome_fantasia: string | null; logradouro: string | null; numero: string | null;
        complemento: string | null; bairro: string | null; cep: string | null; situacao: string; valida_ate: string | null;
        cnaes: string[]; area_m2: number | null; empregados: number | null; tem_licenca: boolean;
      };
      pedido_aberto: string | null;
    };

export type Analise =
  | { erro: string }
  | { atividades: Atividade[]; documentos: Record<'medio' | 'alto', DocumentoRequerido[]> };

export type ResultadoPedido =
  | { erro: string }
  | { protocolo: string; token: string; risco: Risco; provisoria_ate: string | null; codigo_verificacao: string | null;
      aviso?: string; id?: string };

export type ResultadoDenuncia = { erro: string } | { protocolo: string; token: string; aviso?: string };

export type Acompanhamento = {
  tipo: 'pedido' | 'denuncia'; protocolo: string; situacao: string; recebida_em: string; aberto: boolean;
  nome?: string; cnpj?: string; risco?: Risco; pedido?: string; exigencia?: string | null; prazo?: string | null;
  parecer?: string | null; provisoria_ate?: string | null; codigo_verificacao?: string | null;
  categoria?: string; resposta?: string | null;
  andamentos: { quando: string; texto: string }[];
  anexos: { nome: string; tipo: string; enviado_em: string }[];
};

export type ResultadoAcompanhar = { erro?: string; ok?: string; dados?: Acompanhamento; token?: string } | undefined;

/** Maior risco entre as atividades, com as respostas do Anexo IV (resposta "sim" → alto). */
export function riscoFinal(
  atividades: Atividade[], respostas: Record<number, boolean | undefined>,
): { risco: Risco; estadual: boolean } {
  const ordem: Record<Risco, number> = { nao_sujeito: 0, baixo: 1, medio: 2, alto: 3 };
  let r = 'nao_sujeito' as Risco;
  let nMun = 0, nEst = 0, principalEst = false;
  atividades.forEach((a, i) => {
    let x: Risco = a.risco;
    if (x === 'medio' && a.perguntas.some((p) => respostas[p.numero])) x = 'alto';
    if (ordem[x] > ordem[r]) r = x;
    if (x !== 'nao_sujeito') {
      if (a.competencia === 'estado') { nEst++; if (i === 0) principalEst = true; } else nMun++;
    }
  });
  return { risco: r, estadual: principalEst || (nEst > 0 && nMun === 0) };
}
