-- Dados iniciais do ambiente LOCAL de desenvolvimento.
-- Em produção, municípios e usuários são criados pelo script scripts/novo-municipio.mjs.

insert into public.municipios (id, slug, nome, uf, codigo_receita, orgao_nome, secretaria_nome,
                               responsavel_nome, responsavel_cargo)
values ('00000000-0000-0000-0000-000000000771', 'cururupu', 'Cururupu', 'MA', '0771',
        'Vigilância Sanitária Municipal', 'Secretaria Municipal de Saúde',
        'Coordenação da VISA', 'Coordenador(a) de Vigilância Sanitária')
on conflict do nothing;

-- Taxas da LC nº 367/2014: ficam no fim deste arquivo, copiadas de supabase/cururupu-taxas-lc367.sql
-- (o mesmo arquivo que se roda no SQL Editor em produção). Ao mudar um, copie para o outro.

-- Usuários de teste (senha: visa1234)
insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                        confirmation_token, recovery_token, email_change_token_new, email_change)
values
  ('00000000-0000-0000-0000-000000000000', '11111111-1111-1111-1111-111111111111', 'authenticated', 'authenticated',
   'coordenacao@teste.local', crypt('visa1234', gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', '22222222-2222-2222-2222-222222222222', 'authenticated', 'authenticated',
   'fiscal@teste.local', crypt('visa1234', gen_salt('bf')), now(),
   '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', '')
on conflict do nothing;

insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
select gen_random_uuid(), u.id, u.id::text, jsonb_build_object('sub', u.id::text, 'email', u.email), 'email', now(), now(), now()
  from auth.users u where u.email in ('coordenacao@teste.local', 'fiscal@teste.local')
on conflict do nothing;

insert into public.membros (user_id, municipio_id, papel, nome, matricula) values
  ('11111111-1111-1111-1111-111111111111', '00000000-0000-0000-0000-000000000771', 'coordenacao', 'Ana Coordenação', '0001'),
  ('22222222-2222-2222-2222-222222222222', '00000000-0000-0000-0000-000000000771', 'fiscal', 'Bruno Fiscal', '0002')
on conflict do nothing;

-- =====================================================================
-- Cururupu: taxas sanitárias do Código Tributário (LC nº 367/2014)
-- Rodar no SQL Editor do Supabase DEPOIS da migration 20261212000006.
-- Pode rodar de novo: atualiza o que já existe.
--
-- Fontes:
--   • Art. 126 e Tabelas XX (licença/alvará) e XXI (fiscalização), em UFIM
--   • Tabela XXII: porte pelo parâmetro de maior porte (área, investimento, empregados)
--   • Art. 526: UFIM = R$ 1,00 em 2015, reajustada todo ano pelo IGP-M, por decreto
--
-- Decisões de interpretação (podem ser mudadas na tabela taxas):
--   • Licença (Tab. XX) e fiscalização (Tab. XXI) se somam, na abertura e em cada renovação
--     (art. 122 V: a taxa é a soma de duas atividades; art. 126: "tabelas em anexo").
--   • Tab. XX: indústria (CNAE 10 a 33) 150; ambulante de alimentação 15; comércio e serviços
--     de saúde 90; demais atividades 20.
--   • Tab. XXI: item próprio da atividade quando existe; senão, item 25 (geral, por porte).
--     Com várias atividades, vale o item de maior valor (não soma).
--   • Itens sem CNAE próprio (clínica de estética, clínica odontológica, piscina pública…) a VISA
--     escolhe no estabelecimento (tabela taxas_estabelecimento).
--   • UFIM: não foi encontrado decreto publicado. Os valores de 2016 a 2026 são ESTIMADOS
--     (R$ 1,00 corrigido pelo IGP-M). Quando houver decreto, troque o valor e marque estimado = false.
-- =====================================================================
do $$
declare m uuid;
begin
  select id into m from public.municipios where slug = 'cururupu';
  if m is null then raise notice 'Município cururupu não encontrado; nada feito.'; return; end if;

  update public.municipios set
    unidade_fiscal_sigla = 'UFIM',
    porte_faixas = '[
      {"porte": "minimo",  "area_m2": 80,   "investimento": 2000,    "empregados": 2},
      {"porte": "pequeno", "area_m2": 200,  "investimento": 20000,   "empregados": 5},
      {"porte": "medio",   "area_m2": 1000, "investimento": 200000,  "empregados": 10},
      {"porte": "grande",  "area_m2": 4000, "investimento": 2000000, "empregados": 100},
      {"porte": "excepcional"}
    ]'::jsonb
  where id = m;

  insert into public.unidades_fiscais (municipio_id, ano, valor, ato, estimado, observacao) values
    (m, 2015, 1.000000, 'LC nº 367/2014, art. 526', false, 'Valor fixado no Código Tributário'),
    (m, 2016, 1.105443, null, true, 'R$ 1,00 corrigido pelo IGP-M de 2015 (10,54%)'),
    (m, 2017, 1.184932, null, true, 'Corrigido pelo IGP-M de 2016 (7,19%)'),
    (m, 2018, 1.178621, null, true, 'Corrigido pelo IGP-M de 2017 (-0,53%)'),
    (m, 2019, 1.267632, null, true, 'Corrigido pelo IGP-M de 2018 (7,55%)'),
    (m, 2020, 1.360397, null, true, 'Corrigido pelo IGP-M de 2019 (7,32%)'),
    (m, 2021, 1.675179, null, true, 'Corrigido pelo IGP-M de 2020 (23,14%)'),
    (m, 2022, 1.973236, null, true, 'Corrigido pelo IGP-M de 2021 (17,79%)'),
    (m, 2023, 2.080944, null, true, 'Corrigido pelo IGP-M de 2022 (5,46%)'),
    (m, 2024, 2.014805, null, true, 'Corrigido pelo IGP-M de 2023 (-3,18%)'),
    (m, 2025, 2.146497, null, true, 'Corrigido pelo IGP-M de 2024 (6,54%)'),
    (m, 2026, 2.124126, null, true, 'Corrigido pelo IGP-M de 2025 (-1,04%). IGP-M: FGV, série do Ipeadata')
  on conflict (municipio_id, ano) do update
    set valor = excluded.valor, ato = excluded.ato, estimado = excluded.estimado, observacao = excluded.observacao
    where public.unidades_fiscais.estimado;   -- não sobrescreve valor já confirmado por decreto

  -- taxas do modelo anterior (valores de referência do relatório técnico): desativadas
  update public.taxas set ativa = false
   where municipio_id = m and tipo = 'outra'
     and codigo in ('FISC-MEDIO', 'FISC-VEIC', 'ALVARA', 'PROJETO', 'ABERTURA', 'RENOVACAO');

  insert into public.taxas (municipio_id, codigo, tabela, item, ordem, tipo, descricao, base_legal, aplica_a,
                            cobranca, calculo, em_unidade_fiscal, valor, valores_porte, cnaes, padrao) values
  -- Tabela XX — Taxa de licença da Vigilância Sanitária (alvará)
  (m, 'XX-13.4', 'XX', '13.4', 11, 'licenca', 'Alvará sanitário — atividades industriais', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 150, null,
     '{10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33}', false),
  (m, 'XX-13.3', 'XX', '13.3', 12, 'licenca', 'Alvará sanitário — estabelecimento comercial de interesse da saúde', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 90, null, '{46,47,56,75,7729,86,1091102,1096100}', false),
  (m, 'XX-13.2', 'XX', '13.2', 13, 'licenca', 'Alvará sanitário — venda ambulante (anual)', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 15, null, '{5612}', false),
  (m, 'XX-13.6', 'XX', '13.6', 14, 'licenca', 'Alvará sanitário — demais atividades sujeitas à Vigilância Sanitária', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 20, null, '{}', true),
  (m, 'XX-13.1', 'XX', '13.1', 31, 'evento', 'Alvará sanitário — venda ambulante até 30 dias', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'por_evento', 'fixo', true, 3, null, '{}', false),
  (m, 'XX-13.5', 'XX', '13.5', 32, 'evento', '2ª via de alvará sanitário', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'por_evento', 'fixo', true, 20, null, '{}', false),

  -- Tabela XXI — Taxa de fiscalização sanitária
  (m, 'XXI-01', 'XXI', '1',  21, 'fiscalizacao', 'Fiscalização — academias de ginástica', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{9313,8591}', false),
  (m, 'XXI-04', 'XXI', '4',  21, 'fiscalizacao', 'Fiscalização — clínicas de estética', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-05', 'XXI', '5',  21, 'fiscalizacao', 'Fiscalização — clínicas de vacinação', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{8630506}', false),
  (m, 'XXI-06', 'XXI', '6',  21, 'fiscalizacao', 'Fiscalização — clínicas médicas e policlínicas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{86305}', false),
  (m, 'XXI-07', 'XXI', '7',  21, 'fiscalizacao', 'Fiscalização — clínicas odontológicas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-08', 'XXI', '8',  21, 'fiscalizacao', 'Fiscalização — coleta de amostras', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 30, null, '{}', false),
  (m, 'XXI-09', 'XXI', '9',  21, 'fiscalizacao', 'Fiscalização — comércio de aparelhos médico-hospitalares', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{4773,7729203}', false),
  (m, 'XXI-10', 'XXI', '10', 21, 'fiscalizacao', 'Fiscalização — comércio de aparelhos ortopédicos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-11', 'XXI', '11', 21, 'fiscalizacao', 'Fiscalização — comércio de material odontológico', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{4645103}', false),
  (m, 'XXI-12', 'XXI', '12', 21, 'fiscalizacao', 'Fiscalização — consultórios de fonoaudiologia', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 110, null, '{8650006}', false),
  (m, 'XXI-13', 'XXI', '13', 21, 'fiscalizacao', 'Fiscalização — consultórios de medicina veterinária', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{7500}', false),
  (m, 'XXI-14', 'XXI', '14', 21, 'fiscalizacao', 'Fiscalização — consultórios de psicologia', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 110, null, '{8650003}', false),
  (m, 'XXI-15', 'XXI', '15', 21, 'fiscalizacao', 'Fiscalização — consultórios médicos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{8630503}', false),
  (m, 'XXI-16', 'XXI', '16', 21, 'fiscalizacao', 'Fiscalização — consultórios odontológicos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{8630504}', false),
  (m, 'XXI-17', 'XXI', '17', 21, 'fiscalizacao', 'Fiscalização — dispensários de medicamentos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-18', 'XXI', '18', 21, 'fiscalizacao', 'Fiscalização — distribuidores de alimentos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 250, null, '{463,4691}', false),
  (m, 'XXI-19', 'XXI', '19', 21, 'fiscalizacao', 'Fiscalização — distribuidores de medicamentos e cosméticos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 250, null, '{4644,4646}', false),
  (m, 'XXI-20', 'XXI', '20', 21, 'fiscalizacao', 'Fiscalização — estabelecimentos de hidroterápicos e saunas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{9609205}', false),
  (m, 'XXI-21', 'XXI', '21', 21, 'fiscalizacao', 'Fiscalização — estabelecimentos de prótese dentária', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{3250706}', false),
  (m, 'XXI-22', 'XXI', '22', 21, 'fiscalizacao', 'Fiscalização — farmácias homeopáticas e ervanários', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{4771703}', false),
  (m, 'XXI-23', 'XXI', '23', 21, 'fiscalizacao', 'Fiscalização — gabinetes de massagista', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{}', false),
  (m, 'XXI-24', 'XXI', '24', 21, 'fiscalizacao', 'Fiscalização — gabinetes de podologia', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{8690904}', false),
  (m, 'XXI-25', 'XXI', '25', 22, 'fiscalizacao', 'Fiscalização — indústria, comércio e serviços em geral (por porte)', 'LC nº 367/2014, art. 126, Tabelas XXI e XXII',
     'estabelecimento', 'anual', 'por_porte', true, 70,
     '{"minimo": 70, "pequeno": 100, "medio": 150, "grande": 210, "excepcional": 350}', '{}', true),
  (m, 'XXI-26', 'XXI', '26', 21, 'fiscalizacao', 'Fiscalização — farmácias de manipulação', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 100, null, '{4771702}', false),
  (m, 'XXI-28', 'XXI', '28', 21, 'fiscalizacao', 'Fiscalização — óticas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 120, null, '{4774,3250709}', false),
  (m, 'XXI-29', 'XXI', '29', 21, 'fiscalizacao', 'Fiscalização — piscinas públicas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-31', 'XXI', '31', 21, 'fiscalizacao', 'Fiscalização — salões de beleza e estética', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 60, null, '{9602501,9602502}', false),
  (m, 'XXI-32', 'XXI', '32', 21, 'fiscalizacao', 'Fiscalização — transportadoras de pacientes', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{8622,8621602}', false),
  (m, 'XXI-33', 'XXI', '33', 21, 'fiscalizacao', 'Fiscalização — transportadoras de alimentos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{4930201,4930202}', false),
  (m, 'XXI-34', 'XXI', '34', 21, 'fiscalizacao', 'Fiscalização — transportadoras de medicamentos e cosméticos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{}', false),
  (m, 'XXI-35', 'XXI', '35', 21, 'fiscalizacao', 'Fiscalização — transportadoras de saneantes', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{}', false),
  -- Tabela XXI — veículos
  (m, 'XXI-36', 'XXI', '36', 25, 'fiscalizacao', 'Fiscalização — veículo de transporte de produtos', 'LC nº 367/2014, art. 126, Tabela XXI', 'veiculo', 'anual', 'fixo', true, 60, null, '{}', false),
  (m, 'XXI-37', 'XXI', '37', 25, 'fiscalizacao', 'Fiscalização — veículo de transporte de pacientes', 'LC nº 367/2014, art. 126, Tabela XXI', 'veiculo', 'anual', 'fixo', true, 60, null, '{}', false),
  -- Tabela XXI — cobradas quando acontecem
  (m, 'XXI-02', 'XXI', '2',  33, 'evento', 'Alteração de endereço', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'por_evento', 'fixo', true, 30, null, '{}', false),
  (m, 'XXI-03', 'XXI', '3',  34, 'evento', 'Alteração de responsável técnico', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'por_evento', 'fixo', true, 30, null, '{}', false),
  (m, 'XXI-27', 'XXI', '27', 35, 'evento', 'Inspeção sanitária a pedido (por porte)', 'LC nº 367/2014, art. 126, Tabelas XXI e XXII',
     'estabelecimento', 'por_evento', 'por_porte', true, 35,
     '{"minimo": 35, "pequeno": 50, "medio": 75, "grande": 105, "excepcional": 150}', '{}', false),
  (m, 'XXI-30', 'XXI', '30', 36, 'evento', 'Registro de regularidade', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'por_evento', 'fixo', true, 30, null, '{}', false)
  on conflict (municipio_id, codigo) do update set
    tabela = excluded.tabela, item = excluded.item, ordem = excluded.ordem, tipo = excluded.tipo,
    descricao = excluded.descricao, base_legal = excluded.base_legal, aplica_a = excluded.aplica_a,
    cobranca = excluded.cobranca, calculo = excluded.calculo, em_unidade_fiscal = excluded.em_unidade_fiscal,
    valor = excluded.valor, valores_porte = excluded.valores_porte, cnaes = excluded.cnaes,
    padrao = excluded.padrao, ativa = true;
end $$;
