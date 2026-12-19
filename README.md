# VISA — plataforma de Vigilância Sanitária municipal

Uma instalação atende vários municípios. Cada prefeitura enxerga só os próprios dados: o isolamento é feito no
banco, por RLS, a partir da tabela `membros`.

## Como está organizado

| Pasta | O que tem |
|---|---|
| `supabase/migrations/` | Esquema, situação sanitária, fila por risco, verificação pública, RLS e classificação de risco por CNAE |
| `supabase/seed.sql` | Cururupu, taxas da LC 367/2014 e dois usuários de teste (só ambiente local) |
| `supabase/cururupu-taxas-lc367.sql` | Taxas, UFIM e faixas de porte de Cururupu (rodar no SQL Editor em produção) |
| `supabase/instalar-banco.sql` | Todas as migrations num arquivo só, para banco novo |
| `supabase/aplicar-producao-AAAAMMDD.sql` | Cada atualização do banco de produção, em transação e com resumo no fim |
| `scripts/importar-receita.mjs` | Importa a base aberta do CNPJ da Receita para todos os municípios ativos |
| `scripts/novo-municipio.mjs` | Cadastra uma prefeitura nova e o primeiro usuário |
| `.github/workflows/importar-receita.yml` | Roda a importação todo dia 20 (a Receita publica a base por volta do dia 15) |
| `src/app/` | Telas (Next.js) |

## Regras que o banco garante

- **Situação** de cada estabelecimento (`v_estabelecimentos`): em dia, vencendo, vencido, sem alvará, encerrado
  (CNPJ inativo na Receita), estadual (licenciado pela SUVISA/SES-MA) ou não sujeito (atividade não exige alvará).
- **Risco e competência** vêm dos CNAEs, pela lista oficial da Resolução CIB/MA nº 88/2020 (`cnae_risco`, 243 CNAEs).
  Anexo I = alto, Anexo II = médio, Anexo III = médio até que as perguntas do Anexo IV (`cnae_perguntas`) indiquem
  alto. CNAE fora da lista é baixo risco ou não sujeito, dispensado de licença. Vale o maior risco entre as atividades.
  O estabelecimento é **estadual** quando a atividade principal é de competência do Estado, ou quando todas as
  atividades sujeitas são. Cada município pode ajustar CNAE a CNAE (`cnae_risco_municipio`, risco e competência) ou
  fixar o risco de um estabelecimento.
- **Taxas** (`taxas_devidas(estabelecimento)`): por item do Código Tributário, com prefixos de CNAE, valor fixo ou
  por porte, em reais ou na unidade fiscal do município (`unidades_fiscais`, um valor por ano). O porte sai das faixas
  do município (`municipios.porte_faixas`), pelo maior entre área, empregados e capital social; a VISA pode fixá-lo
  (`estabelecimentos.porte_visa`) e escolher o item de taxa de um estabelecimento (`taxas_estabelecimento`).
- **Fila**: pontua risco, tempo irregular, denúncias abertas e exigências vencidas.
- **Alvará**: numeração anual por município, código de verificação público e hash encadeado com o
  alvará anterior. Depois de emitido não pode ser editado nem apagado, só cancelado com motivo.
  `auditar_cadeia(municipio_id)` aponta qualquer registro adulterado direto no banco.
- **Papéis**: `admin` e `coordenacao` emitem alvará, indeferem pedidos, alteram taxas e geram cobrança; `fiscal`
  registra inspeções e lavra autos; `atendimento` cadastra, registra pedidos de balcão e denúncias.
- **Pedidos de licença** (`solicitacoes`, protocolo `P-2026-00001`): chegam pelo portal, pelo balcão ou transcritos
  da REDESIM/JUCEMA (`origem = 'redesim'` e `protocolo_externo`). O risco é recalculado no banco com as respostas do
  Anexo IV. Baixo risco é dispensado e atividade estadual é recusada com a orientação certa. Médio risco com
  autodeclaração recebe **licença provisória** (`PV-XXXX-XXXX`, Lei 13.874/2019 art. 3º), se
  `municipios.provisoria_medio_risco` estiver ligado (padrão), válida por `provisoria_dias` (180) ou até a decisão.
  Tramitação: recebida → em análise → pendente/vistoria → deferida (ao emitir o alvará) ou indeferida.
- **Denúncias** (`D-2026-00001`): o cidadão registra pelo portal, anônimo se quiser (o nome não é gravado). O código
  de acompanhamento é guardado só como hash, para pedidos e denúncias.
- **Inspeção com roteiro** (`roteiros`: alimentos/RDC 216, serviços de saúde, geral): calcula a conformidade. Item
  crítico não conforme gera **auto de interdição**; exigência com prazo gera **termo de notificação**. Uma inspeção
  de retorno satisfatória encerra as notificações abertas.
- **Autos** numerados por tipo e ano, imutáveis depois de lavrados (só o andamento muda); o auto de infração abre
  prazo de defesa (`prazo_defesa_dias`, 15). `v_prazos` reúne todos os prazos abertos.
- **Cobrança**: `gerar_lancamentos` lança as taxas do exercício (sem duplicar), `exportar_lancamentos` monta o
  lote para o sistema de arrecadação (SIA) e `registrar_pagamentos` lê o retorno com os pagamentos. Cada taxa
  precisa do código da receita no SIA (`taxas.codigo_receita`), e cada estabelecimento da inscrição municipal.

## Colocar no ar (Supabase na nuvem)

1. Crie o projeto em supabase.com (região São Paulo).
2. Aplique o banco:
   ```
   npx supabase link --project-ref <ref-do-projeto>
   npx supabase db push
   ```
3. Copie `.env.example` para `.env.local` e preencha com as chaves do projeto.
4. Cadastre o município:
   ```
   node scripts/novo-municipio.mjs --nome "Cururupu" --uf MA --email coordenacao@... --responsavel "Nome"
   ```
5. Importe a base da Receita (baixa cerca de 6,7 GB; rode num servidor ou pelo GitHub Actions):
   ```
   node scripts/importar-receita.mjs
   ```
6. Publique o site (Vercel ou outro host Node) com as mesmas variáveis do `.env.local`.

## Desenvolvimento local

```
npm install
npm run db:local          # Supabase local no Docker (aplica migrações e seed)
npm run dev
```

Usuários de teste: `coordenacao@teste.local` e `fiscal@teste.local`, senha `visa1234`.

## Entrega de 17/12/2026

Consulte o [roteiro de implantação e testes](docs/Implantacao%20Cururupu.md). O pacote incremental `supabase/aplicar-producao-20261217.sql` reúne as migrações 08 a 11 para bancos atualizados até 13/12. A instalação completa já as inclui. Aplique o pacote incremental ou as migrações individuais, conforme a forma de instalação adotada.

- `npm test` testa o simulador e a importação e executa as migrações em PostgreSQL temporário com PGlite e estruturas locais de teste para auth e storage. Não usa o banco conectado.
- `npm run build` e `npm run demo` iniciam a demonstração em http://127.0.0.1:3197/demonstracao. No Windows, use também o atalho na raiz do repositório. Não habilite VISA_DEMO_LOCAL em produção.
- Em Cururupu, `/taxas/simulador` lê o cadastro municipal. A página de demonstração utiliza exclusivamente os exemplos locais. O catálogo da minuta é uma versão de simulação em `src/lib/minuta-cururupu.json`. O banco mantém histórico das alterações em taxas a partir da migração 11.
- `/veiculos` reúne cadastro, inspeções, licenças com QR Code e cobrança anual da frota vinculada. `/gestao` permite configurar o município e importar CSV e XLSX. `/pedidos/servicos` acompanha os pedidos de serviços avulsos.
- `/cobranca` mostra totais lançados, recebidos e vencidos e exporta o relatório. O SIA continua com CSV genérico até homologação do leiaute ADTR. REDESIM/JUCEMA automática depende de convênio.
- O rascunho da inspeção usa sessionStorage. A tela deve estar carregada antes de sair da internet. Envio e anexos dependem de rede.

### Avisos de vencimento

O script do servidor roda em simulação por padrão. Defina VISA_MUNICIPIO e as variáveis de servidor do Supabase. Para envio autorizado, configure VISA_SMTP_URL e VISA_REMETENTE no ambiente privado do servidor, defina VISA_AUTORIZAR_EMAIL=sim e use `npm run avisos -- --enviar`. Para automatizar, use essa chamada em um agendador diário após homologar o remetente. A tabela avisos_vencimento evita duplicidade por licença. Em caso de falha SMTP, confira a entrega e a linha reservada com enviado_em nulo antes de qualquer reenvio.

## Endereço de cada prefeitura (subdomínio)

Igual ao Sistema ASCOM: cada prefeitura entra por `{slug}.DOMINIO_BASE` (ex.: `cururupu.visa.com.br`).

- No endereço da prefeitura, a tela de entrada mostra brasão, nome e fotos da cidade, e o sistema fica preso
  àquele município (sem troca). Quem não é da equipe dele vê "Sem acesso a esta prefeitura".
- Subdomínio sem prefeitura ativa: "Endereço não encontrado".
- O domínio raiz é da equipe da plataforma (troca de município liberada).
- DNS: aponte `*.DOMINIO_BASE` (curinga) para o servidor. Em teste, `DOMINIO_BASE=localhost` e
  `http://cururupu.localhost:3100` (Chrome e Edge resolvem `*.localhost` sozinhos).
- O servidor precisa de `SUPABASE_SERVICE_ROLE_KEY` para ler a identidade da prefeitura antes do login e para o
  portal do empresário e do cidadão (`/portal`, público): todo envio passa por funções do banco liberadas só para
  essa chave.

Brasão e fotos da entrada (até 6, com legenda e crédito), depois da migration `20261211000005_marca_municipio.sql`:

```bash
node scripts/marca-municipio.mjs scripts/municipios/cururupu.json
```

## Processos e taxas municipais • 19/12/2026

- [Fluxo da equipe e consultas do SIGFácil](docs/Fluxo-VISA.md)
- [Conferência do anexo da minuta de Cururupu](docs/Conferencia-taxas.md). Para reproduzir, instale PyMuPDF e execute `python scripts/conferir-minuta.py "caminho-do-pdf"`.
- Atualização a partir de 17/12. Em cópia de homologação, aplique apenas `supabase/aplicar-producao-20261219.sql`. Para instalação vazia, use o instalador completo. Preserve um backup antes de atualizar produção. A aplicação depende das novas funções, publique depois da migração. Teste as duas rotas do banco com `npm test` e, com VISA_TEST_INSTALADOR=1, `node tests/banco.mjs`.
- Em Gestão, ative os serviços adicionais por município. A migração preserva a disponibilidade anterior de Cururupu. Não altera o catálogo de outros municípios.
- Em Taxas, a coordenação cadastra valores fixos em reais, código de receita e fundamento de cada ato. No pedido em análise ou vistoria, selecione as tarifas, revise o total e confirme a justificativa. Quando aplicável, use códigos distintos por atividade fiscalizada. Não duplique fatos já cobrados pelo lote anual. O sistema evita repetição da mesma tarifa no exercício e da abertura no estabelecimento. Confirme antes de adotar regras que admitam várias emissões da mesma tarifa por exercício.
- Não há sincronização automática com o Estado. Os valores simulados de Cururupu permanecem separados. A arrecadação usa a exportação e o retorno já disponíveis em Cobrança.
