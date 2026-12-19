import Link from 'next/link';
import { contexto } from '@/lib/contexto';

const passos = [
  ['Entrada','Confira o CNPJ ou o protocolo externo antes de cadastrar. Para processos estaduais, selecione a origem REDESIM e transcreva o protocolo.','Registrar pedido','/pedidos/novo'],
  ['Triagem','Confira atividades, risco e competência. Oriente os casos dispensados ou de competência estadual. Assuma os pedidos municipais.','Analisar recebidos','/pedidos'],
  ['Documentos','Se faltar um documento, descreva a exigência e o prazo. Quando chegar a resposta, revise os anexos e retome a análise.','Acompanhar exigências','/pedidos?f=pendentes'],
  ['Taxas aplicáveis','Confira a regra municipal para abertura, fiscalização por atividade e emissão. Registre os itens no pedido e acompanhe o pagamento em Cobrança.','Revisar pedidos','/pedidos?f=analise'],
  ['Vistoria, quando necessária','Registre a visita. Se houver irregularidade, verifique autos e prazos, solicite correções e encaminhe para retorno. A visita satisfatória permite continuar a análise.','Abrir vistorias','/pedidos?f=vistoria'],
  ['Decisão e acompanhamento','A coordenação fundamenta o indeferimento ou emite o alvará. Confira o documento na ficha e acompanhe a validade.','Ver decisões','/pedidos?f=concluidos'],
];
export default async function Fluxo(){
  const {municipio}=await contexto();
  return <>
    <Link href="/pedidos">‹ Pedidos de licença</Link>
    <div className="cabeca"><div><h1>Fluxo de licenciamento</h1>
      <p className="apoio">{municipio.nome} · Roteiro de trabalho da equipe municipal</p></div></div>
    <details className="bloco" style={{padding:18,marginBottom:20}}>
      <summary style={{cursor:'pointer'}}><strong>Como localizar um processo no SIGFácil</strong></summary>
      <p>Em Manutenção SIGFácil, escolha o caminho de consulta.</p>
      <div className="grade-2">
        <p><strong>Dados Empresa</strong><br/>Nome ou CNPJ → pesquisar → conferir cadastro.</p>
        <p><strong>Consultar Processo VISA</strong><br/>Protocolo, CNPJ ou nome → filtrar por atividade, período, órgão ou andamento → pesquisar → conferir situação e datas.</p>
      </div>
      <p className="pequeno">A consulta exibe uma opção de exportação. A transferência para a LOGOS é manual. O perfil consultado não permitiu confirmar o fluxo interno de decisões do Estado.</p>
    </details>
    <ol style={{padding:0,listStyle:'none',maxWidth:850}}>
      {passos.map(([nome,texto,acao,url],i)=><li key={nome}>
        {i>0&&<div aria-hidden style={{paddingLeft:24,fontSize:22}}>↓</div>}
        <section className="bloco" style={{padding:20}}>
          <h2><span className="etiqueta info">0{i+1}</span> {nome}</h2>
          <p style={{marginBlock:12}}>{texto}</p><Link href={url}>{acao} →</Link>
          {i===4&&<> · <Link href="/prazos">Conferir prazos</Link></>}
        </section>
      </li>)}
    </ol>
  </>;
}
