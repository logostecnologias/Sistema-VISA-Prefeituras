/* eslint-disable @next/next/no-img-element */
import Link from 'next/link';
import { FormEntrar } from './FormEntrar';
import { VitrineCidade } from './Vitrine';
import { Brasao } from '@/components/Brasao';
import { LogosAssinatura } from '@/components/LogosAssinatura';
import { marcaDoEndereco, type MarcaPublica } from '@/lib/marca';

export const metadata = { title: 'Entrar' };

export default async function Entrar({ searchParams }: { searchParams: Promise<{ erro?: string }> }) {
  const [{ erro }, endereco] = await Promise.all([searchParams, marcaDoEndereco()]);
  const pref = endereco.prefeitura?.ativo ? endereco.prefeitura : null;
  const fotos = pref?.fotos_entrada ?? [];

  if (endereco.slug && !pref) {
    return (
      <main className="aviso-pagina">
        <div>
          <h1>Endereço não encontrado</h1>
          <p>
            Não há nenhuma prefeitura ativa em <strong>{endereco.host}</strong>. Confira o link que a coordenação da
            Vigilância Sanitária enviou para você.
          </p>
        </div>
      </main>
    );
  }

  return (
    <main className="entrar">
      <section className={`lado-marca${fotos.length ? ' com-fotos' : ''}`}>
        {fotos.length > 0 && <VitrineCidade fotos={fotos} />}
        <div className="camada">{pref ? <Identidade pref={pref} claro /> : <Sistema />}</div>
        <div className="camada">
          <p className="grande">
            Licenciar, fiscalizar e acompanhar cada estabelecimento {pref ? `de ${pref.nome}` : 'do município'}.
          </p>
          <p style={{ marginTop: 18 }}>
            Cadastro de empresas a partir da Receita Federal, emissão de alvará sanitário com verificação pública e
            fiscalização orientada pelo risco sanitário da atividade.
          </p>
        </div>
        <p className="pequeno camada">
          {pref ? `Acesso restrito a servidores da Prefeitura Municipal de ${pref.nome}.` : 'Acesso restrito a servidores autorizados.'}{' '}
          Consulta pública: <Link href="/verificar">confira a autenticidade de um alvará sanitário</Link>.
          <span className="assinatura-linha"><LogosAssinatura escuro /></span>
        </p>
      </section>

      <section className="lado-form">
        <div style={{ width: '100%', maxWidth: 360 }}>
          <div className="identidade-cel">{pref ? <Identidade pref={pref} /> : <Sistema />}</div>
          <h1 style={{ marginBottom: 6 }}>Acesso ao sistema</h1>
          <p className="mudo" style={{ marginBottom: 24 }}>
            Área restrita aos servidores da Vigilância Sanitária. Use o e-mail e a senha que a coordenação enviou para você.
          </p>
          {erro === 'sem-municipio' && (
            <p className="aviso erro" style={{ marginBottom: 16 }}>
              Seu usuário ainda não está ligado a nenhum município. Peça à coordenação para incluir você na equipe.
            </p>
          )}
          <FormEntrar />
          <div className="assinatura-cel"><LogosAssinatura /></div>
        </div>
      </section>
    </main>
  );
}

/** Brasão + nome da prefeitura do endereço acessado. */
function Identidade({ pref, claro = false }: { pref: MarcaPublica; claro?: boolean }) {
  return (
    <div className={`instituicao${claro ? ' clara' : ''}`}>
      {pref.brasao_url ? (
        <span className="moldura-brasao"><img src={pref.brasao_url} alt={`Brasão de ${pref.nome}`} /></span>
      ) : (
        <Brasao url={null} nome={pref.nome} tamanho={52} />
      )}
      <div>
        <span>Prefeitura Municipal de</span>
        <strong className="ente">{pref.nome} - {pref.uf}</strong>
        <span>{pref.secretaria_nome ? `${pref.secretaria_nome}, ` : ''}{pref.orgao_nome}</span>
      </div>
    </div>
  );
}

/** Domínio raiz (equipe da plataforma) ou endereço sem prefeitura. */
function Sistema() {
  return (
    <div className="instituicao">
      <Brasao url={null} nome="V" tamanho={40} />
      <div>
        <strong>Sistema de Vigilância Sanitária Municipal</strong>
        <span>Secretaria Municipal de Saúde</span>
      </div>
    </div>
  );
}
