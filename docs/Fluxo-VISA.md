# Consulta estadual e licenciamento municipal

## SIGFácil observado em homologação

```mermaid
flowchart TD
 A[Manutenção SIGFácil] --> B[Dados Empresa]
 B --> C[Nome ou CNPJ]
 C --> D[Pesquisar cadastro]
 A --> E[Consultar Processo VISA]
 E --> F[Protocolo, CNPJ ou nome]
 F --> G[Atividade, período, usuário, órgão, documento, situação]
 G --> H[Listagem de protocolos e datas]
 H --> I[Opção de exportação]
 H -. Transferência manual .-> J[LOGOS • Registrar pedido REDESIM]
```

O perfil consultado exibia limite de 2.500 registros e seletor com 54 opções, incluindo a opção inicial. A lista de filtros não determina a ordem de tramitação. A exportação, o arquivo, o escopo territorial e as transições de decisão estaduais continuam sem validação. O [treinamento do CBMMA, páginas 28 a 31](https://cbm.ssp.ma.gov.br/wp-content/uploads/2025/11/TREINAMENTO-SISTEMA-VOX-revisado-em-19-de-junho-de-2025-3.pdf) exemplifica a consulta por protocolo em outro órgão.

## LOGOS • roteiro municipal

```mermaid
flowchart TD
 A[Fila de irregulares] --> B[Ficha do estabelecimento]
 B --> C{Pedido aberto?}
 C -->|Sim| D[Pedido existente]
 C -->|Não| E[Iniciar regularização]
 F[Portal, balcão ou transcrição REDESIM] --> E
 E --> G{Risco e competência}
 G -->|Dispensa ou estadual| H[Orientar requerente]
 G -->|Municipal sujeito| D
 D --> I[Assumir análise]
 I --> J{Documentos completos?}
 J -->|Não| K[Exigência com prazo]
 K --> L[Complementação]
 L --> I
 J -->|Sim| M[Conferir incidência das taxas locais]
 M -->|Lançamentos selecionados| N[Cobrança e retorno do pagamento]
 M --> O{Vistoria necessária?}
 O -->|Sim| P[Inspeção vinculada]
 P -->|Exigências| Q[Auto e prazo]
 Q --> R[Correção e retorno]
 R --> P
 P -->|Interdição, fechado ou não localizado| S[Revisar ocorrência e providências]
 S --> R
 O -->|Não| T[Decisão da coordenação]
 P -->|Satisfatória| T
 N -. Conferir situação financeira .-> T
 T -->|Deferir| U[Emissão e conclusão atômicas]
 T -->|Indeferir ou cancelar| V[Decisão motivada]
 U --> W[Verificação, vencimento e renovação]
```

A arrecadação é acompanhada separadamente. A equipe confere se a quitação é exigida pela regra municipal. Não há bloqueio geral por saldo. A emissão por pedido exige análise, anexos obrigatórios e resultado satisfatório se houver vistoria. Um resultado satisfatório não revoga automaticamente uma interdição. Serviços adicionais são ativados em Gestão. Para testar um novo município, habilite os serviços somente após a equipe validar o catálogo e os roteiros locais.
