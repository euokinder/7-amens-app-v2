-- =====================================================================
-- App em inglês (EUA) - pop-up da aula "The Holy Mass in Practice" (09/12/2026)
-- =====================================================================
-- Pedido do Arthur (09/12): MVP para medir o interesse da base dos EUA numa
-- oferta de "entender a missa". Pop-up que chama para uma AULA (a VSL),
-- dentro do app, em /en-mass-lesson.
--
-- AS REGRAS:
--   - aparece para TODAS as clientes do app em inglês, inclusive as que o
--     "na dúvida, nada" dos Arcanjos e do Cântico deixava sem pop-up (esta
--     oferta não é um extra que ela possa já ter comprado);
--   - quem acabou de comprar só vê a partir do 2º dia de app
--     (min_journey_day = 2); quem já está no 2º dia ou depois vê na próxima
--     vez que abrir o app;
--   - tocou no botão na 1ª vez: não aparece mais (a série 'missa');
--   - não tocou: aparece de novo no próximo dia em que ela abrir o app;
--     no máximo 2 dias (as campanhas _1 e _2);
--   - teste A/B: metade das clientes vê sempre a versão "a" (o teste de 3
--     perguntas) e a outra metade sempre a "b" (a avó e o neto). O sorteio
--     é pelo id dela, então é o mesmo em qualquer celular;
--   - continua valendo "no máximo um pop-up por dia". A aula vem antes dos
--     Arcanjos e do Cântico (sort 5 e 6): quem tinha um deles para ver no
--     mesmo dia vê no dia seguinte.
--
-- O QUE MUDA NO BANCO:
--   1. en_offer_campaigns ganha duas colunas: ab_group ('a', 'b' ou vazio =
--      todas) e series (campanhas da mesma série param quando ela toca em
--      qualquer uma);
--   2. a trava de offered_product passa a aceitar 'missa';
--   3. en_claim_offer é trocada (mesma assinatura, a en-api não muda): só
--      acrescenta o A/B, a série e a "dúvida" que agora só barra Arcanjos e
--      Cântico. Para os pop-ups que já existem, nada muda;
--   4. as 4 campanhas da aula, LIGADAS.
--
-- A VENDA: o pop-up leva utm_source=app-en, utm_medium=popup,
-- utm_campaign=missa e utm_content=<versão>-<exibição>. A página da aula
-- cola essas etiquetas no link do checkout (KashPay), e elas seguem para a
-- Utmify. Quem chega na página sem pop-up leva utm_content=sem-popup.
--
-- ORDEM: banco de TESTE (o agente) -> PRODUÇÃO (o Arthur, no SQL Editor).
-- Pode rodar de novo.
-- =====================================================================


-- 1. As colunas novas.
alter table public.en_offer_campaigns add column if not exists ab_group text;
alter table public.en_offer_campaigns add column if not exists series text;
alter table public.en_offer_campaigns drop constraint if exists en_offer_campaigns_ab_check;
alter table public.en_offer_campaigns add constraint en_offer_campaigns_ab_check
  check (ab_group is null or ab_group in ('a', 'b'));


-- 2. A trava do produto oferecido aceita a aula.
alter table public.en_offer_campaigns drop constraint if exists en_offer_campaigns_offered_check;
alter table public.en_offer_campaigns add constraint en_offer_campaigns_offered_check
  check (offered_product is null or offered_product in ('arcangeles', 'cantico', 'missa'));


-- 3. A escolha do pop-up. Igual à de 03-popups.sql, com três acréscimos
--    marcados com [A/B], [SÉRIE] e [DÚVIDA].
create or replace function public.en_claim_offer(p_customer_id uuid, p_zone text)
returns table(campaign_key text, eyebrow text, headline text, body text, cta_label text, dismiss_label text, target_url text, offer_type text)
language plpgsql set search_path to ''
as $function$
#variable_conflict use_column
declare
  v_email text;
  v_first date;
  v_today date;
  v_day integer;
  v_source text;
  v_owned text[];
  v_unknown integer;
  v_doubt boolean;
  v_group text;
begin
  select c.email, c.first_access_on into v_email, v_first
  from public.en_customers c where c.id = p_customer_id;
  if v_email is null then return; end if;

  v_today := (now() at time zone p_zone)::date;
  -- Sem primeiro acesso gravado, hoje é o primeiro acesso (como a jornada).
  v_first := coalesce(v_first, v_today);
  v_day := (v_today - v_first) + 1;

  -- [A/B] O grupo dela: metade 'a', metade 'b', sempre o mesmo.
  v_group := case when get_byte(decode(md5(p_customer_id::text), 'hex'), 0) % 2 = 0 then 'a' else 'b' end;

  -- Carga manual de antes da função de pagamento: não se sabe o que ela comprou.
  select a.source into v_source
  from public.en_access a where a.customer_id = p_customer_id and a.product = 'app';

  -- O que ela comprou, pedido por pedido (02-compras.sql).
  with pagos as (
    select distinct on (p.pedido) p.produtos
    from public.en_pedidos_pagos p
    where p.customer_id = p_customer_id
       or (p.customer_id is null and lower(p.email) = v_email)
    order by p.pedido
  )
  select coalesce((select array_agg(distinct x) from pagos, unnest(pagos.produtos) x), '{}'::text[]),
         (select count(*) from pagos where produtos is null or cardinality(produtos) = 0)
  into v_owned, v_unknown;

  -- [DÚVIDA] Antes, a dúvida encerrava a função (nenhum pop-up). Agora ela só
  -- barra os pop-ups dos extras que ela pode já ter (Arcanjos e Cântico).
  v_doubt := coalesce(v_source = 'import', false)
             or not (v_unknown = 0 or (v_unknown = 1 and not ('principal' = any(v_owned))));

  -- Os extras liberados à mão no painel também contam como dela. Extra
  -- retirado no painel não conta.
  select v_owned || coalesce(array_agg(a.product), '{}'::text[])
  into v_owned
  from public.en_access a
  where a.customer_id = p_customer_id
    and a.product in ('arcangeles', 'cantico')
    and a.status = 'active';

  -- Já apareceu um pop-up hoje, no dia dela? Então hoje não aparece outro.
  if exists (
    select 1 from public.en_offer_events e
    where e.customer_id = p_customer_id
      and e.shown_at is not null
      and (e.shown_at at time zone p_zone)::date = v_today
  ) then
    return;
  end if;

  insert into public.en_offer_events(customer_id, campaign_key)
  select p_customer_id, c.key
  from public.en_offer_campaigns c
  where c.enabled
    and c.target_url is not null
    and not (c.excluded_products && v_owned)
    and (c.min_journey_day is null or v_day >= c.min_journey_day)
    and (c.first_access_from is null or v_first >= c.first_access_from)
    and (c.first_access_before is null or v_first < c.first_access_before)
    and (c.ab_group is null or c.ab_group = v_group)                              -- [A/B]
    and not (v_doubt and coalesce(c.offered_product, '') in ('arcangeles', 'cantico'))  -- [DÚVIDA]
    and not exists (                                                              -- [SÉRIE]
      select 1 from public.en_offer_events s
      join public.en_offer_campaigns sc on sc.key = s.campaign_key
      where s.customer_id = p_customer_id and s.clicked_at is not null
        and c.series is not null and sc.series = c.series
    )
    and not exists (
      select 1 from public.en_offer_events s
      where s.customer_id = p_customer_id and s.campaign_key = c.key
    )
  order by c.sort_order, c.key
  limit 1
  on conflict do nothing;

  return query
  select c.key, c.eyebrow, c.headline, c.body, c.cta_label, c.dismiss_label, c.target_url, c.offer_type
  from public.en_offer_events e
  join public.en_offer_campaigns c on c.key = e.campaign_key
  where e.customer_id = p_customer_id
    and e.shown_at is null
    and e.clicked_at is null
    and c.enabled
    and c.target_url is not null
    and not (c.excluded_products && v_owned)
    and (c.min_journey_day is null or v_day >= c.min_journey_day)
    and (c.first_access_from is null or v_first >= c.first_access_from)
    and (c.first_access_before is null or v_first < c.first_access_before)
    and (c.ab_group is null or c.ab_group = v_group)
    and not (v_doubt and coalesce(c.offered_product, '') in ('arcangeles', 'cantico'))
    and not exists (
      select 1 from public.en_offer_events s
      join public.en_offer_campaigns sc on sc.key = s.campaign_key
      where s.customer_id = p_customer_id and s.clicked_at is not null
        and c.series is not null and sc.series = c.series
    )
  order by e.claimed_at, c.sort_order
  limit 1;
end;
$function$;
revoke all on function public.en_claim_offer(uuid, text) from public, anon, authenticated;
grant execute on function public.en_claim_offer(uuid, text) to service_role;


-- 4. As 4 campanhas da aula. offer_type 'aula' = o desenho de aula do
--    js/en/oferta.js (foto do padre com o play, selo FREE LESSON).
--    Versão a = "versão 2" do chat (o teste de 3 perguntas).
--    Versão b = "versão 3" do chat (a avó e o neto).
--    No corpo, as linhas que começam com "1.", "2.", "3." viram lista; a
--    última linha vai em destaque.
insert into public.en_offer_campaigns
  (key, enabled, sort_order, offer_type, eyebrow, headline, body, cta_label, dismiss_label, target_url,
   offered_product, excluded_products, min_journey_day, first_access_from, first_access_before, ab_group, series)
values
 ('en_missa_a_1', true, 5, 'aula',
  'Free lesson',
  'Lifelong Catholics fail this 3-question test',
  '1. What are the 2 main parts of the Mass?
2. Why does the priest mix water into the wine?
3. When exactly does the bread become the Body of Christ?
Missed even one? This free lesson was made for you.',
  'Show me the answers', 'Maybe later',
  'https://setemadrugadas.com.br/en-mass-lesson?utm_source=app-en&utm_medium=popup&utm_campaign=missa&utm_content=v2-1a-exibicao',
  'missa', '{}', 2, null, null, 'a', 'missa'),

 ('en_missa_a_2', true, 6, 'aula',
  'Free lesson',
  'Lifelong Catholics fail this 3-question test',
  '1. What are the 2 main parts of the Mass?
2. Why does the priest mix water into the wine?
3. When exactly does the bread become the Body of Christ?
Missed even one? This free lesson was made for you.',
  'Show me the answers', 'Maybe later',
  'https://setemadrugadas.com.br/en-mass-lesson?utm_source=app-en&utm_medium=popup&utm_campaign=missa&utm_content=v2-2a-exibicao',
  'missa', '{}', 2, null, null, 'a', 'missa'),

 ('en_missa_b_1', true, 5, 'aula',
  'Free lesson',
  '"Grandma, why does everyone stand up now?"',
  'After 40 years of Sunday Mass, most of us couldn''t answer.
In this free lesson, a priest explains every gesture of the Mass, so you never have to stay quiet again.',
  'Watch the lesson', 'Maybe later',
  'https://setemadrugadas.com.br/en-mass-lesson?utm_source=app-en&utm_medium=popup&utm_campaign=missa&utm_content=v3-1a-exibicao',
  'missa', '{}', 2, null, null, 'b', 'missa'),

 ('en_missa_b_2', true, 6, 'aula',
  'Free lesson',
  '"Grandma, why does everyone stand up now?"',
  'After 40 years of Sunday Mass, most of us couldn''t answer.
In this free lesson, a priest explains every gesture of the Mass, so you never have to stay quiet again.',
  'Watch the lesson', 'Maybe later',
  'https://setemadrugadas.com.br/en-mass-lesson?utm_source=app-en&utm_medium=popup&utm_campaign=missa&utm_content=v3-2a-exibicao',
  'missa', '{}', 2, null, null, 'b', 'missa')
on conflict (key) do nothing;


-- =====================================================================
-- CONFERÊNCIA E RESULTADO (leve: as duas tabelas são pequenas)
-- =====================================================================
-- Taxa de clique por versão (cada cliente conta uma vez):
-- select c.ab_group as versao,
--        count(distinct e.customer_id) filter (where e.shown_at is not null)   as viram,
--        count(distinct e.customer_id) filter (where e.clicked_at is not null) as tocaram,
--        round(100.0 * count(distinct e.customer_id) filter (where e.clicked_at is not null)
--              / nullif(count(distinct e.customer_id) filter (where e.shown_at is not null), 0), 1) as pct
--   from public.en_offer_campaigns c
--   join public.en_offer_events e on e.campaign_key = c.key
--  where c.series = 'missa'
--  group by c.ab_group order by c.ab_group;
--
-- Por exibição (1ª e 2ª vez):
-- select c.key,
--        count(*) filter (where e.shown_at is not null)   as apareceu,
--        count(*) filter (where e.clicked_at is not null) as tocou,
--        count(*) filter (where e.dismissed_at is not null) as fechou
--   from public.en_offer_campaigns c
--   left join public.en_offer_events e on e.campaign_key = c.key
--  where c.series = 'missa' group by c.key order by c.key;
--
-- A VENDA: na Utmify/KashPay, utm_campaign = missa; utm_content diz a
-- versão (v2 = teste de 3 perguntas, v3 = avó e neto) e a exibição.
--
-- DESLIGAR O POP-UP DA AULA (sem build, sem apagar nada):
-- update public.en_offer_campaigns set enabled = false where series = 'missa';
--
-- VOLTAR A FUNÇÃO ANTERIOR: rodar de novo o passo 4 de 03-popups.sql.
-- =====================================================================
