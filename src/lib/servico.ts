import { cache } from 'react';
import { createClient } from '@supabase/supabase-js';
import { SUPABASE_URL } from './supabase';
import { marcaDoEndereco } from './marca';
import type { FotoEntrada } from './marca';

/**
 * Cliente com a chave de serviço, só para o portal público (sem login).
 * Nunca vai ao navegador. Toda escrita do portal passa por funções do banco
 * (portal_solicitar, portal_denunciar, portal_complementar) que validam tudo de novo.
 */
export function supabaseServico() {
  const chave = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!chave) throw new Error('SUPABASE_SERVICE_ROLE_KEY não configurada: o portal público não funciona sem ela.');
  return createClient(SUPABASE_URL, chave, { auth: { persistSession: false } });
}

export type PrefeituraPortal = {
  servicos_ativos: boolean; id: string; slug: string; nome: string; uf: string; orgao_nome: string; secretaria_nome: string | null;
  brasao_url: string | null; contato_publico: string | null; provisoria_medio_risco: boolean; provisoria_dias: number;
  texto_autodeclaracao: string | null; fotos_entrada: FotoEntrada[];
};

/** Prefeitura do portal pelo slug (só se ativa e com o portal ligado). */
export const prefeituraDoPortal = cache(async (slug: string): Promise<PrefeituraPortal | null> => {
  if (!/^[a-z0-9-]+$/.test(slug)) return null;
  const endereco = await slugDoEndereco();
  if (endereco && endereco !== slug) return null;
  const { data } = await supabaseServico().from('municipios').select('*').eq('slug', slug).maybeSingle();
  if (!data || !data.ativo || data.portal_ativo === false) return null;
  return {
    servicos_ativos: data.servicos_ativos ?? (data.slug === 'cururupu'), id: data.id, slug: data.slug, nome: data.nome, uf: data.uf, orgao_nome: data.orgao_nome,
    secretaria_nome: data.secretaria_nome, brasao_url: data.brasao_url, contato_publico: data.contato_publico ?? null,
    provisoria_medio_risco: data.provisoria_medio_risco ?? false, provisoria_dias: data.provisoria_dias ?? 180,
    texto_autodeclaracao: data.texto_autodeclaracao ?? null, fotos_entrada: data.fotos_entrada ?? [],
  };
});

/** Slug do endereço acessado ({slug}.DOMINIO_BASE), quando houver. */
export async function slugDoEndereco() {
  return (await marcaDoEndereco()).slug;
}
