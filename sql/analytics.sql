USE crm_lifecycle_assignment;

-- Results below use the 2026-11-16 snapshot and rules v1. Amounts in USD.
-- 1. Current stage, one row per canonical lead.
SELECT stage, COUNT(*) AS leads
FROM lifecycle
GROUP BY stage
ORDER BY leads DESC, stage;
-- stage        | leads
-- Subscriber   | 82
-- SQL          | 26
-- Opportunity  | 23
-- MQL          | 19
-- Support      | 17
-- Onboarding   | 14
-- Lapsed       | 13
-- Disqualified | 11
-- Active       | 10
-- Dormant      | 10
-- Renewal      | 8
-- Lost         | 7

-- 2. Team workload including zero counts for priorities within each team.
SELECT team, SUM(priority = 'P1') AS p1, SUM(priority = 'P2') AS p2,
       SUM(priority = 'P3') AS p3, COUNT(*) AS total
FROM lifecycle
GROUP BY team
ORDER BY total DESC, team;
-- team                          | p1 | p2 | p3 | total
-- Marketing Nurture             | 0  | 19 | 93 | 112
-- Inside Sales                  | 34 | 0  | 0  | 34
-- Reactivation                  | 0  | 0  | 17 | 17
-- Service                       | 8  | 9  | 0  | 17
-- Enterprise Sales              | 15 | 0  | 0  | 15
-- Customer Success (Onboarding) | 0  | 14 | 0  | 14
-- Win-back                      | 0  | 13 | 0  | 13
-- Account Management            | 0  | 0  | 10 | 10
-- Renewals                      | 4  | 4  | 0  | 8

-- 3. Total lifetime purchases for customers expiring in 0 to 60 days.
-- Include the Service overlap even though these leads are absent from the Renewals file.
SELECT COUNT(*) AS customers, ROUND(COALESCE(SUM(ltv_cents), 0) / 100, 2) AS ltv_usd,
       ROUND(COALESCE(SUM(CASE WHEN team = 'Service' THEN ltv_cents ELSE 0 END), 0)
           / 100, 2) AS with_service_usd
FROM lifecycle
WHERE in_renewal_window = 1;
-- customers | ltv_usd  | with_service_usd
-- 12        | 423000.00 | 137000.00

-- 4. First-touch source. All clean leads are eligible for the denominator.
-- SQL, open Opportunity or any customer qualifies. Rank on the unrounded ratio.
SELECT l.source, SUM(c.sql_or_better) AS qualified, COUNT(*) AS leads,
       ROUND(100.0 * AVG(c.sql_or_better), 2) AS share_pct
FROM leads l JOIN lifecycle c USING (lead_id)
GROUP BY l.source
ORDER BY AVG(c.sql_or_better) DESC, leads DESC, l.source;
-- source      | qualified | leads | share_pct
-- Paid Search | 19        | 34    | 55.88
-- Trade Show  | 16        | 30    | 53.33
-- Referral    | 17        | 34    | 50.00
-- Website     | 19        | 40    | 47.50
-- Webinar     | 15        | 34    | 44.12
-- Outbound    | 12        | 32    | 37.50
-- Partner     | 13        | 36    | 36.11

-- 5. One result per customer, regardless of the number of unresolved high tickets.
-- Rank equal lifetime values equally. Ticket counts come from the ticket table only.
WITH high_tickets AS (
    SELECT lead_id, COUNT(*) AS high_count
    FROM tickets
    WHERE severity = 'High' AND status IN ('Open', 'Pending', 'Escalated')
    GROUP BY lead_id
)
SELECT DENSE_RANK() OVER (ORDER BY c.ltv_cents DESC) AS value_rank,
       c.lead_id, l.company, t.high_count, ROUND(c.ltv_cents / 100, 2) AS ltv_usd
FROM high_tickets t JOIN lifecycle c USING (lead_id) JOIN leads l USING (lead_id)
WHERE c.contract_end IS NOT NULL
ORDER BY value_rank, c.lead_id;
-- value_rank | lead_id | company              | high_count | ltv_usd
-- 1          | L0118   | Pioneer Finance 91   | 1          | 120000.00
-- 2          | L0139   | Apex Foods 36        | 1          | 60000.00
-- 2          | L0175   | Summit Labs 79       | 1          | 60000.00
-- 3          | L0228   | Apex Health 48       | 1          | 24000.00
-- 4          | L0133   | Cedar Studio 72      | 1          | 12000.00
-- 5          | L0037   | Pioneer Logistics 58 | 1          | 5000.00
-- 5          | L0123   | North Finance 65     | 1          | 5000.00
