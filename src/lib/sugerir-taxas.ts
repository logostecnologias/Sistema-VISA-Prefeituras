type Regra={id:string;modalidade_pedido:string;cnaes?:string[]|null};
export function sugerirTaxasMunicipais(taxas:Regra[],atividades:string[],inicial:boolean){
 const ids=new Set<string>();
 const revisar=new Set<string>();
 for(const tipo of ['abertura','fiscalizacao','emissao']){
  if(tipo==='abertura'&&!inicial) continue;
  const candidatas=taxas.filter(t=>t.modalidade_pedido===tipo);
  for(const codigo of new Set(tipo==='fiscalizacao'?atividades:atividades.slice(0,1))){
   const aplicaveis=candidatas.filter(t=>t.cnaes?.includes(codigo));
   if(aplicaveis.length===1)ids.add(aplicaveis[0].id);
   else revisar.add((tipo==='fiscalizacao'?'fiscalização':tipo==='emissao'?'emissão':'abertura')+' · '+codigo);
  }
 }
 return {ids:[...ids],revisar:[...revisar]};
}