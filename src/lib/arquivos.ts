import type { SupabaseClient } from '@supabase/supabase-js';

export const TIPOS_ACEITOS = ['application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif'];
export const ACCEPT = '.pdf,.jpg,.jpeg,.png,.webp,.heic,application/pdf,image/*';
export const LIMITE_ARQUIVO = 10 * 1024 * 1024;
export const LIMITE_TOTAL = 24 * 1024 * 1024;

export type ArquivoEnviado = { tipo: string; nome: string; caminho: string; tamanho: number; mime: string };

/** Arquivos do formulário: campos "doc:<tipo>" ou o nome indicado. Confere tipo e tamanho. */
export function arquivosDoForm(form: FormData, prefixo = 'doc:'): { tipo: string; arquivo: File }[] | string {
  const lista: { tipo: string; arquivo: File }[] = [];
  let total = 0;
  for (const [campo, valor] of form.entries()) {
    if (!campo.startsWith(prefixo) || !(valor instanceof File) || valor.size === 0) continue;
    const mime = valor.type || 'application/octet-stream';
    if (!TIPOS_ACEITOS.includes(mime)) return `O arquivo "${valor.name}" não é PDF nem imagem.`;
    if (valor.size > LIMITE_ARQUIVO) return `O arquivo "${valor.name}" passa de 10 MB.`;
    total += valor.size;
    lista.push({ tipo: campo.slice(prefixo.length) || 'outros', arquivo: valor });
  }
  if (total > LIMITE_TOTAL) return 'Os arquivos somam mais de 24 MB. Envie os maiores depois, pelo acompanhamento.';
  if (lista.length > 20) return 'Envie no máximo 20 arquivos de cada vez.';
  return lista;
}

/** Envia ao armazenamento privado "documentos" na pasta do pedido/denúncia. */
export async function enviarArquivos(
  sb: SupabaseClient, pasta: string, lista: { tipo: string; arquivo: File }[],
): Promise<{ enviados: ArquivoEnviado[]; falhas: string[] }> {
  const enviados: ArquivoEnviado[] = [];
  const falhas: string[] = [];
  for (const { tipo, arquivo } of lista) {
    const ext = (arquivo.name.split('.').pop() || 'bin').toLowerCase().replace(/[^a-z0-9]/g, '').slice(0, 5) || 'bin';
    const caminho = `${pasta}/${crypto.randomUUID()}.${ext}`;
    const { error } = await sb.storage.from('documentos').upload(caminho, arquivo, { contentType: arquivo.type });
    if (error) falhas.push(arquivo.name);
    else enviados.push({ tipo, nome: arquivo.name.slice(0, 200), caminho, tamanho: arquivo.size, mime: arquivo.type });
  }
  return { enviados, falhas };
}
