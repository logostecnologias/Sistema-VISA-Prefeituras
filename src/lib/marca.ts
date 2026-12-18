import { cache } from 'react';
import { headers } from 'next/headers';
import { createClient } from '@supabase/supabase-js';
import { lerEndereco } from './dominio';
import { SUPABASE_URL } from './supabase';

export type FotoEntrada = { url: string; legenda?: string | null; credito?: string | null };

/** Só o que pode aparecer antes do login (tela de entrada). */
export type MarcaPublica = {
  id: string; slug: string; nome: string; uf: string; ativo: boolean;
  orgao_nome: string; secretaria_nome: string | null; brasao_url: string | null; fotos_entrada: FotoEntrada[];
};

export async function hostAtual() {
  const h = await headers();
  return h.get('x-forwarded-host') ?? h.get('host');
}

/** Qual prefeitura este endereço representa. Memorizado por requisição. */
export const marcaDoEndereco = cache(async () => {
  const host = await hostAtual();
  const endereco = lerEndereco(host);
  let prefeitura: MarcaPublica | null = null;
  const chave = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (endereco.slug && chave) {
    // Lido no servidor com a chave secreta (nunca vai ao navegador); select('*') para não quebrar
    // se uma coluna nova ainda não existir. Só os campos públicos saem daqui.
    const sb = createClient(SUPABASE_URL, chave, { auth: { persistSession: false } });
    const { data } = await sb.from('municipios').select('*').eq('slug', endereco.slug).maybeSingle();
    if (data) {
      const { id, slug, nome, uf, ativo, orgao_nome, secretaria_nome, brasao_url, fotos_entrada } = data;
      prefeitura = { id, slug, nome, uf, ativo, orgao_nome, secretaria_nome, brasao_url, fotos_entrada: fotos_entrada ?? [] };
    }
  }
  return { ...endereco, host, prefeitura };
});
