import { marcaDoEndereco } from '@/lib/marca';
import { sair } from '../acoes';

export const metadata = { title: 'Sem acesso' };

export default async function SemAcesso() {
  const { prefeitura, host } = await marcaDoEndereco();
  return (
    <main className="aviso-pagina">
      <div>
        <h1>Sem acesso a esta prefeitura</h1>
        <p>
          Seu usuário não faz parte da equipe da Vigilância Sanitária
          {prefeitura ? ` de ${prefeitura.nome}` : ` em ${host}`}. Se você trabalha em outro município, entre pelo
          endereço da sua prefeitura. Se deveria ter acesso aqui, peça à coordenação para incluir você na equipe.
        </p>
        <form action={sair} style={{ marginTop: 20 }}>
          <button className="botao secundario">Sair e entrar com outro usuário</button>
        </form>
      </div>
    </main>
  );
}
