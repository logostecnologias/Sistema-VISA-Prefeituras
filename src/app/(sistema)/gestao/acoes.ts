'use server';
import { createHash } from 'node:crypto';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import type { Estado } from '@/app/acoes';
import { revalidatePath } from 'next/cache';
import { lerPlanilha } from '@/lib/planilhas';

export async function configurar(_: Estado, f: FormData): Promise<Estado> {
  const { municipio: m, papel } = await contexto();
  if (papel !== 'admin' || f.get('municipio') !== m.id)
    return { erro: 'Somente o administrador do município pode alterar os parâmetros.' };
  const dados: Record<string, number | string | boolean | null> = {};
  for (const [k, max] of Object.entries({
    validade_alvara_meses: 120,
    dias_aviso_vencimento: 365,
    prazo_analise_dias: 180,
    prazo_denuncia_dias: 180,
    prazo_defesa_dias: 90,
    vencimento_dias: 365,
    provisoria_dias: 365,
  })) {
    const n = Number(f.get(k));
    if (!Number.isInteger(n) || n < (k === 'provisoria_dias' ? 30 : 1) || n > max)
      return { erro: 'Confira ' + k.replaceAll('_', ' ') + '.' };
    dados[k] = n;
  }
  if ('servicos_ativos' in m) dados.servicos_ativos = f.get('servicos_ativos') === 'sim';
  for (const k of ['portal_ativo', 'provisoria_medio_risco']) dados[k] = f.get(k) === 'sim';
  for (const k of ['responsavel_nome', 'responsavel_cargo', 'contato_publico', 'sistema_arrecadacao'])
    dados[k] =
      String(f.get(k) ?? '')
        .trim()
        .slice(0, 500) || null;
  const sb = await supabaseServidor();
  const { error } = await sb.from('municipios').update(dados).eq('id', m.id).select('id').single();
  if (error) return { erro: error.message };
  revalidatePath('/', 'layout');
  return { ok: 'Parâmetros atualizados.' };
}
export async function codigoReceita(_: Estado, f: FormData): Promise<Estado> {
  const { municipio: m, papel } = await contexto();
  if (m.id !== f.get('municipio') || !pode.configurar(papel)) return { erro: 'Sem permissão.' };
  const codigo = String(f.get('codigo') ?? '').trim();
  if (!codigo || codigo.length > 30) return { erro: 'Código inválido.' };
  const { error } = await (
    await supabaseServidor()
  )
    .from('taxas')
    .update({ codigo_receita: codigo })
    .eq('municipio_id', m.id)
    .eq('id', String(f.get('id')))
    .select('id')
    .single();
  if (error) return { erro: error.message };
  revalidatePath('/taxas');
  return { ok: 'Código atualizado.' };
}

type Retorno = { erro?: string; ok?: string; chave?: string; amostra?: string[]; total?: number };
export async function importar(_: Retorno, f: FormData): Promise<Retorno> {
  const { municipio: m, papel } = await contexto();
  if (!pode.configurar(papel) || f.get('municipio') !== m.id)
    return { erro: 'Confirme o município e o perfil de acesso.' };
  const arq = f.get('arquivo'),
    tipo = String(f.get('tipo'));
  if (!(arq instanceof File)) return { erro: 'Escolha um arquivo.' };
  try {
    const linhas = await lerPlanilha(arq, tipo);
    const chave = createHash('sha256')
      .update(JSON.stringify([m.id, tipo, linhas]))
      .digest('hex');
    if (f.get('chave') !== chave)
      return {
        chave,
        total: linhas.length,
        amostra: linhas.slice(0, 4).map((r) => Object.values(r).filter(Boolean).join(' · ')),
      };
    const sb = await supabaseServidor();
    const { error, data } = await sb.rpc('importar_cadastro', {
      p_municipio: m.id,
      p_tipo: tipo,
      p_linhas: linhas,
    });
    if (error) return { erro: 'Nenhuma alteração no lote. ' + error.message };
    revalidatePath('/', 'layout');
    return {
      ok: data + ' registros incluídos ou complementados. ' + (linhas.length - Number(data)) + ' já existentes.',
    };
  } catch (e) {
    return { erro: e instanceof Error ? e.message : 'Confira o arquivo.' };
  }
}
