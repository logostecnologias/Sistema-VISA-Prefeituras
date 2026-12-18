import { notFound } from 'next/navigation';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { Simulador } from '@/components/Simulador';
import { nomeDe } from '@/lib/formato';
import type { Empresa } from '@/lib/simulacao';

export default async function Pagina({ searchParams }: { searchParams: Promise<{ id?: string }> }) {
  const { municipio: m } = await contexto();
  if (m.slug !== 'cururupu') notFound();
  const sb = await supabaseServidor();
  const { id } = await searchParams;
  const [receita, uf, frota, padroes, locais] = await Promise.all([
    sb.rpc('receita_estimada', { p_municipio: m.id }),
    sb
      .from('unidades_fiscais')
      .select('estimado,ano')
      .eq('municipio_id', m.id)
      .lte('ano', new Date().getFullYear())
      .order('ano', { ascending: false })
      .limit(1)
      .maybeSingle(),
    sb
      .from('veiculos')
      .select('id', { count: 'exact', head: true })
      .eq('municipio_id', m.id)
      .in('tipo_carga', ['alimentos', 'misto', 'agua']),
    sb.from('cnae_risco').select('prefixo,competencia,risco,anexo'),
    sb.from('cnae_risco_municipio').select('cnae,competencia,risco').eq('municipio_id', m.id),
  ]);
  if ([receita, uf, frota, padroes, locais].some((r) => r.error))
    return <p className="aviso erro">Falha ao carregar as referências. Recarregue a página antes de comparar.</p>;
  const empresas: Empresa[] = [];
  for (let de = 0; ; de += 500) {
    const { data, error } = await sb
      .from('v_estabelecimentos')
      .select(
        'id,nome_fantasia,razao_social,cnpj,porte,cnae_principal,cnaes_secundarios,risco,competencia,situacao',
      )
      .eq('municipio_id', m.id)
      .order('id')
      .range(de, de + 499);
    if (error || !data) return <p className="aviso erro">Cadastro incompleto. Tente carregar novamente.</p>;
    for (const e of data) {
      const pendencias: string[] = [];
      const cnaes = [...new Set<string>([e.cnae_principal, ...e.cnaes_secundarios].filter(Boolean))].filter(
        (c) => {
          const p = padroes.data?.find((x) => x.prefixo === c);
          const l = locais.data?.find((x) => x.cnae === c);
          if (
            (l?.competencia ?? p?.competencia) !== 'municipio' ||
            !['alto', 'medio'].includes(l?.risco ?? p?.risco)
          )
            return false;
          if (p?.anexo === 'III' && !l?.risco) pendencias.push('questionário ' + c);
          return true;
        },
      );
      empresas.push({
        id: e.id,
        nome: nomeDe(e),
        cnaes,
        porte: e.porte || 'Porte a confirmar',
        risco: e.risco,
        competencia: e.competencia,
        situacao: e.situacao,
        pendencias,
      });
    }
    if (data.length < 500) break;
  }
  if (id && !empresas.some((e) => e.id === id)) notFound();
  return (
    <Simulador
      empresas={empresas.sort((a, b) => a.nome.localeCompare(b.nome, 'pt-BR'))}
      inicial={id}
      frota={frota.count ?? 0}
      atual={
        uf.data
          ? (receita.data as { valor: number }[]).reduce((s, r) => s + Math.round(Number(r.valor) * 100), 0)
          : null
      }
      estimada={!!uf.data?.estimado || uf.data?.ano !== new Date().getFullYear()}
    />
  );
}
