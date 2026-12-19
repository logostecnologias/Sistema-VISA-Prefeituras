import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { CATEGORIA_DENUNCIA, nomeDe } from '@/lib/formato';
import { FormAcao } from '@/components/FormAcao';
import { registrarDenunciaEquipe } from '@/app/acoes-gestao';

export const metadata = { title: 'Registrar denúncia' };

export default async function NovaDenuncia({ searchParams }: { searchParams: Promise<{ estabelecimento?: string }> }) {
  const { estabelecimento } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const { data: e } = estabelecimento
    ? await sb.from('estabelecimentos').select('id, nome_fantasia, razao_social, cnpj, logradouro, numero, bairro').eq('id', estabelecimento).eq('municipio_id', ctx.municipio.id).maybeSingle()
    : { data: null };
  return (
    <div style={{ maxWidth: 720 }}>
      <p className="pequeno" style={{ marginBottom: 14 }}><Link href="/denuncias">Denúncias</Link></p>
      <div className="cabeca">
        <div>
          <h1>Registrar denúncia</h1>
          <p className="apoio">Denúncia recebida por telefone, no balcão, pela ouvidoria ou por ofício. Recebe protocolo como as do portal.</p>
        </div>
      </div>
      <div className="bloco" style={{ padding: 20 }}>
        <FormAcao
          acao={registrarDenunciaEquipe}
          ocultos={e ? { estabelecimento_id: e.id } : {}}
          botao="Registrar denúncia"
          campos={[
            { nome: 'origem', rotulo: 'Recebida por', tipo: 'opcoes', padrao: 'telefone',
              opcoes: [['telefone', 'Telefone'], ['balcao', 'Balcão'], ['ouvidoria', 'Ouvidoria'], ['oficio', 'Ofício']] },
            { nome: 'categoria', rotulo: 'Assunto', tipo: 'opcoes', obrigatorio: true, opcoes: Object.entries(CATEGORIA_DENUNCIA) },
            { nome: 'descricao', rotulo: 'O que foi relatado', tipo: 'area', obrigatorio: true },
            { nome: 'estabelecimento', rotulo: 'Estabelecimento', padrao: e ? nomeDe(e) : undefined },
            { nome: 'local', rotulo: 'Endereço ou referência', obrigatorio: !e,
              padrao: e ? [e.logradouro, e.numero].filter(Boolean).join(', ') : undefined },
            { nome: 'bairro', rotulo: 'Bairro', padrao: e?.bairro ?? undefined },
            { nome: 'cnpj', rotulo: 'CNPJ (se souber)', padrao: e?.cnpj ?? undefined },
            { nome: 'nome', rotulo: 'Nome do denunciante (deixe em branco se anônima)' },
            { nome: 'contato', rotulo: 'Contato do denunciante' },
          ]}
        />
      </div>
    </div>
  );
}
