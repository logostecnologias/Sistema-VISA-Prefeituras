'use server';
import { revalidatePath } from 'next/cache';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import type { Estado } from '@/app/acoes';

export async function taxaProcesso(_: Estado, f: FormData): Promise<Estado> {
  const { municipio: m, papel } = await contexto();
  if (m.id !== f.get('municipio') || !pode.configurar(papel)) return {erro:'Sem permissão neste município.'};
  const sb = await supabaseServidor();
  const texto = (k:string) => String(f.get(k) ?? '').trim();
  if (texto('pedido')) {
    const {error} = await sb.rpc('lancar_pedido', {
      p_municipio:m.id, p_pedido:texto('pedido'), p_taxas:f.getAll('taxa'), p_motivo:texto('motivo'), p_centavos:Number(texto('centavos'))
    });
    if (error) return {erro:error.message};
    revalidatePath('/pedidos/'+texto('pedido'));
    revalidatePath('/cobranca');
    return {ok:'Taxas lançadas. Acompanhe o retorno em Cobrança.'};
  }
  const valor = texto('valor').replace(',','.');
  const cnaes = [...new Set(texto('cnaes').split(/[,;\s]+/).filter(Boolean))];
  if(cnaes.some(c=>!/^\d{7}$/.test(c))) return {erro:'Informe os CNAEs com sete dígitos separados por vírgulas.'};
  const modalidade = texto('modalidade');
  if (!['abertura','fiscalizacao','emissao'].includes(modalidade) ||
    !/^\d{1,9}(\.\d{1,2})?$/.test(valor) || Number(valor)<=0 ||
    !['codigo','descricao','base_legal','codigo_receita'].every(k=>texto(k).length>0 && texto(k).length<=250))
    return {erro:'Confira os campos e informe um valor positivo com até duas casas decimais.'};
  const {error} = await sb.from('taxas').insert({
    municipio_id:m.id, codigo:texto('codigo'), descricao:texto('descricao'), base_legal:texto('base_legal'),
    codigo_receita:texto('codigo_receita'), valor:Number(valor), modalidade_pedido:modalidade,
    cnaes, tipo:'evento', aplica_a:'estabelecimento', cobranca:'por_evento', calculo:'fixo'
  });
  if (error) return {erro:error.code==='23505'?'Código já utilizado neste município.':error.message};
  revalidatePath('/taxas');
  return {ok:'Taxa disponível para seleção manual nos pedidos deste município.'};
}
