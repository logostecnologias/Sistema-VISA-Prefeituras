import { notFound } from 'next/navigation';
import { prefeituraDoPortal } from '@/lib/servico';
import { FormAcao } from '@/components/FormAcao';
import { servicos } from '@/lib/servicos';
import { solicitarServico } from './acoes';
export default async function Servicos({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  if (slug !== 'cururupu' || !(await prefeituraDoPortal(slug))) notFound();
  return (
    <div className="grade-2">
      <section className="bloco visa-caixa">
        <h1>Serviços sanitários</h1>
        <p>Envie o pedido para análise da equipe. O protocolo não gera cobrança nem licença.</p>
        <FormAcao
          acao={solicitarServico}
          ocultos={{ slug, acao: 'pedir' }}
          botao="Enviar pedido"
          campos={[
            { nome: 'cnpj', rotulo: 'CNPJ', obrigatorio: true },
            {
              nome: 'servico',
              rotulo: 'Serviço',
              obrigatorio: true,
              tipo: 'opcoes',
              opcoes: Object.entries(servicos),
            },
            { nome: 'contato', rotulo: 'E-mail ou telefone', obrigatorio: true },
            {
              nome: 'descricao',
              rotulo: 'Detalhes do pedido',
              tipo: 'area',
              obrigatorio: true,
              ajuda: 'Informe a placa se for um veículo. Não inclua dados de saúde de pacientes.',
            },
          ]}
        />
      </section>
      <section className="bloco visa-caixa">
        <h2>Consultar serviço</h2>
        <FormAcao
          acao={solicitarServico}
          ocultos={{ slug, acao: 'consultar' }}
          botao="Consultar"
          campos={[
            { nome: 'protocolo', rotulo: 'Protocolo S-', obrigatorio: true },
            { nome: 'chave', rotulo: 'Chave de acompanhamento', obrigatorio: true },
          ]}
        />
      </section>
    </div>
  );
}
