export function fluxoPedido(situacao:string, faltam:number, vistoria:string|undefined, saldo:boolean) {
  if (situacao==='deferida') return [5,'Alvará emitido. Confira a validade e acompanhe a renovação.'] as const;
  if (['cancelada','indeferida'].includes(situacao)) return [5,'Processo encerrado. Consulte a decisão e os andamentos.'] as const;
  if (situacao==='recebida') return [0,'Assuma a análise e confira a origem, o risco e os documentos.'] as const;
  if (situacao==='pendente') return [1,'Aguarde a resposta à exigência. Confira os anexos e encaminhe para retorno se necessário.'] as const;
  if (situacao==='vistoria') return [3,'Registre o resultado da vistoria ou do retorno neste pedido.'] as const;
  if (faltam) return [1,'Confira os documentos obrigatórios em falta e solicite a complementação.'] as const;
  if (vistoria && vistoria!=='satisfatorio') return [3,'Confira a irregularidade, os autos e os prazos. Registre a vistoria de retorno antes de deferir.'] as const;
  if (saldo) return [2,'Confira os lançamentos e o retorno do pagamento em Cobrança.'] as const;
  return [4,'Revise as taxas e a necessidade de vistoria. A coordenação pode emitir o alvará ou fundamentar o indeferimento.'] as const;
}
