# VISA Cururupu • entrega para homologação

## Demonstração imediata

Abra **Abrir demonstracao.cmd** na pasta do projeto. O atalho usa a instalação local e abre [o simulador](http://127.0.0.1:3197/demonstracao). A página de demonstração só está disponível com `VISA_DEMO_LOCAL=1`. Mantenha essa variável desativada no servidor publicado.

Os 16 estabelecimentos da demonstração são fictícios. O valor de referência da LC 367/2014 usa a UFIM estimada de 2026 e porte mínimo nos casos por porte. A frota de 1.240 veículos é uma hipótese do relatório. A soma desses conjuntos serve para demonstrar as funções da tela. Não representa uma previsão de receita da Prefeitura.

1. Em **Projeção municipal**, altere a quantidade de veículos. Verifique a estimativa de R$ 166,54 por unidade. A coluna de regularização representa um cenário separado da receita anual.
2. Abra **Cálculo individual** e escolha **Padaria de revenda**. Em abertura, inclua o cadastro inicial. O exemplo soma R$ 49,14, R$ 199,31 e R$ 65,53, totalizando R$ 313,98. Na renovação o exemplo soma R$ 40,95 e R$ 199,31, totalizando R$ 240,26.
3. Em **Serviços avulsos**, procure o item 197.14.2 e inclua 200 m². Saia do campo para atualizar. A referência é R$ 82,00. Teste a isenção e baixe a memória de cálculo.
4. A impressão usa a página exibida. Para obter todas as linhas da projeção ou da frota, use o Excel.

## Preparação do ambiente municipal

| Etapa | Responsável | Verificação |
|---|---|---|
| Banco de homologação | Equipe técnica | Em uma cópia com as atualizações até 13/12, aplicar [o pacote incremental](../supabase/aplicar-producao-20261217.sql). Para banco vazio, usar [a instalação completa](../supabase/instalar-banco.sql). Escolher apenas um caminho. |
| Aplicação | Equipe técnica | Conferir as variáveis de ambiente do README, a URL pública dos QR Codes e a identidade de Cururupu. Executar `npm ci`, `npm test`, `npm run lint`, `npm run build` e `npm start` na raiz do repositório. |
| Gestão municipal | Administração | Conferir signatário, contato, portal, prazos e validade. Verificar acesso dos perfis de atendimento, fiscal e coordenação. |
| Dados | VISA | Baixar os modelos na tela de gestão. Importar empresas, depois veículos e alvarás anteriores. Conferir o resumo de cada lote e amostras das fichas. |
| Taxas | VISA, Tributos e Procuradoria | Conferir a UFIM oficial por exercício, os critérios de porte, os códigos do SIA, o enquadramento de cada atividade, as isenções e a data de exigibilidade. |
| Arrecadação | Tributos e ADTR | Conferir o leiaute do SIA e testar um lote de homologação com retorno, pagamento duplicado e duas placas da mesma empresa. |

### Regras adotadas para o piloto

- A minuta fica isolada das cobranças. O catálogo possui 275 referências dos sete grupos. As cinco instruções de somatório da planilha são regras, sem preço próprio. Os 28 perfis por CNAE são sugestões. Há 16 perfis com licença e fiscalização preenchidas. Referências ambíguas ou incompletas exigem revisão. O simulador soma itens diferentes, sem repetir o mesmo código. A escolha manual vale apenas para a simulação aberta.
- A projeção LC usa a rotina existente. A projeção da minuta inclui só enquadramentos completos. A comparação exige conferir a cobertura. O cadastro da Receita pode não identificar todos os MEIs. Confirmar essa condição antes de qualquer lançamento. O enquadramento de porte pela tabela ambiental XXII e o item 210.04 precisam de conferência municipal.
- Os arquivos CSV ou XLSX têm limite de 5 MB e 5.000 linhas de dados por lote. Use a primeira aba, sem fórmulas e com documentos como texto. Datas em DD/MM/AAAA ou AAAA-MM-DD. Para empresas já existentes, a importação só complementa inscrições municipais vazias. Alvarás antigos ficam no histórico da ficha para conferência, sem renovar, alterar automaticamente a situação da licença ou gerar outro QR Code.
- Em **Veículos**, pesquise a placa, registre vistoria satisfatória e emita o alvará com o perfil de coordenação. Confira o QR Code pela consulta pública. O piloto exige nova vistoria satisfatória para renovar. Para lançar a taxa anual vigente, vincule a empresa e confirme a unidade fiscal oficial e o código da receita. A regra permite um lançamento ativo por veículo por exercício. Confira essas hipóteses com a equipe municipal.
- Em **Serviços sanitários** no portal de Cururupu, o requerente recebe um protocolo S- e uma chave. A consulta ocorre na mesma página. A equipe responde em **Pedidos de licença → Serviços sanitários**. A conclusão do pedido não emite automaticamente certidões, documentos ou guias.
- Na inspeção de estabelecimento aberta com internet, o fiscal pode salvar e recuperar um rascunho na mesma aba. Fotos são anexadas no envio com rede. Apague o rascunho após o envio e não use o recurso em aparelho compartilhado.
- O SIA usa CSV genérico. O DAM permanece no sistema da Prefeitura. Em caso de vários lançamentos com a mesma receita, use o identificador único no retorno. A integração automática com REDESIM/JUCEMA depende do convênio e dos acessos.
- A rotina de avisos considera alvarás de estabelecimentos próximos do vencimento. Para simular, configure `VISA_MUNICIPIO=cururupu` e execute `npm run avisos`. O envio exige servidor SMTP, remetente, autorização e execução com a opção de envio descrita no README. Não há agendamento ativo.

## Critérios para publicação

Conferir o cadastro municipal, as autorizações de cada perfil e os atos oficiais em homologação. Guardar uma cópia de segurança antes de atualizar produção. Validar o arquivo de ida e retorno com a ADTR e conferir os valores com a Fazenda. O pacote desta entrega não promove a minuta a regra de cobrança.
