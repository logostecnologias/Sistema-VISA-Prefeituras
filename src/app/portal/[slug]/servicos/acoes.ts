'use server';
import { prefeituraDoPortal, supabaseServico } from '@/lib/servico';
import { cnpjValido } from '@/lib/cnpj';
import { servicos, andamento } from '@/lib/servicos';
import type { Estado } from '@/app/acoes';

export async function solicitarServico(_: Estado, f: FormData): Promise<Estado> {
  const campo = (k: string) => String(f.get(k) ?? '').trim();
  const pref = await prefeituraDoPortal(campo('slug'));
  if (!pref || pref.slug !== 'cururupu') return { erro: 'Portal indisponível.' };
  const sb = supabaseServico();
  if (campo('acao') === 'consultar') {
    const { data, error } = await sb.rpc('consultar_servico', {
      p_municipio: pref.id,
      p_protocolo: campo('protocolo'),
      p_chave: campo('chave'),
    });
    if (error || !data) return { erro: 'Não foi possível localizar o protocolo. Confira a chave.' };
    return {
      ok: [data.protocolo, servicos[data.servico], andamento[data.situacao], data.resposta]
        .filter(Boolean)
        .join(' • '),
    };
  }
  const cnpj = campo('cnpj')
    .toUpperCase()
    .replace(/[.\/\s-]/g, '');
  if (!cnpjValido(cnpj) || !Object.hasOwn(servicos, campo('servico')))
    return { erro: 'Confira o CNPJ e o serviço.' };
  const { data, error } = await sb.rpc('portal_servico', {
    p_municipio: pref.id,
    p_cnpj: cnpj,
    p_servico: campo('servico'),
    p_contato: campo('contato'),
    p_descricao: campo('descricao'),
  });
  if (error || !data)
    return { erro: 'Falha ao registrar o serviço. Informe contato e descrição com pelo menos 5 caracteres.' };
  return {
    ok: 'Guarde o protocolo ' + data.protocolo + ' e a chave ' + data.chave + ' para acompanhar nesta página.',
  };
}
