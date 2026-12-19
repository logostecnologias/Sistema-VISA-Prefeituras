import {readFileSync, writeFileSync} from 'node:fs';
import {perfis,sugerir,calcular} from '../src/lib/simulacao';
const linha=(codigo:string)=>calcular([{codigo,quantidade:1}]).memoria[0];
const empresas=Object.entries(perfis).map(([codigo,[nome]])=>{
 const fases=['abertura','renovacao'] as const;
 return {codigo,nome,cenarios:fases.map(f=>{
 const s=sugerir([codigo],f);
 return s.pendentes.length?null:calcular(s.linhas).memoria;
 })};
}).sort((a,b)=>Number(b.codigo==='4721102')-Number(a.codigo==='4721102'));
const dados={empresas,veiculo:linha('194.31'),cadastro:linha('217.07')};
writeFileSync('public/apresentacao.html',readFileSync('scripts/apresentacao.html','utf8').replace('/*DADOS*/',JSON.stringify(dados).replaceAll('<','\\u003c')));