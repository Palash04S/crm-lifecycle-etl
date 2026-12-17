SET NAMES utf8mb4;
USE crm_lifecycle_assignment;

DROP PROCEDURE IF EXISTS clean_leads;
DROP PROCEDURE IF EXISTS clean_events;
DROP PROCEDURE IF EXISTS summarize_leads;
DROP PROCEDURE IF EXISTS route_leads;
DROP PROCEDURE IF EXISTS refresh_crm;
DELIMITER $$

-- 1. Clean contacts and match duplicate emails
CREATE PROCEDURE clean_leads(IN p_today DATE)
BEGIN
    -- First tidy the fields. Keep the original row so a rejected ID is traceable.
    CREATE TEMPORARY TABLE checked_leads AS
    WITH normalized AS (
        SELECT ROW_NUMBER() OVER (ORDER BY seq) + 1 AS record_number,
               NULLIF(TRIM(lead_id),'') AS lead_id,
               crm_word(first_name) AS first_name,
               crm_word(last_name) AS last_name,
               LOWER(TRIM(email)) AS mail, TRIM(phone) AS original_phone,
               REGEXP_REPLACE(phone,'[[:space:]().-]','') AS digits,
               NULLIF(TRIM(company),'') AS company, NULLIF(TRIM(company_size),'') AS size_text,
               NULLIF(TRIM(industry),'') AS industry, UPPER(TRIM(country)) AS country_text,
               COALESCE(NULLIF(TRIM(source),''),'Unknown') AS source,
               crm_word(lead_status) AS lead_status,
               crm_date(created_date) AS created_date, NULLIF(TRIM(owner),'') AS owner,
               JSON_OBJECT('lead_id',lead_id,'first_name',first_name,'last_name',last_name,
                   'email',email,'phone',phone,'company',company,'company_size',company_size,
                   'industry',industry,'country',country,'source',source,'lead_status',lead_status,
                   'created_date',created_date,'owner',owner) AS raw_json
        FROM raw_leads
    ), cleaned AS (
        -- Keep valid email addresses and 10-digit local or international phone numbers.
        SELECT n.*,
            CASE WHEN mail REGEXP '^[a-z0-9_%+''-]+([.][a-z0-9_%+''-]+)*@([a-z0-9]([a-z0-9-]*[a-z0-9])?[.])+[a-z]{2,63}$'
                 THEN mail END AS email,
            CASE WHEN digits REGEXP '^([+][1-9][0-9]{9,14}|[0-9]{10})$' THEN digits END AS phone,
            CASE WHEN size_text REGEXP '^[1-9][0-9]{0,8}$' THEN CAST(size_text AS UNSIGNED) END AS company_size,
            CASE WHEN country_text IN ('IN','INDIA') THEN 'IN'
                 WHEN country_text IN ('US','USA','UNITED STATES') THEN 'US'
                 WHEN country_text IN ('GB','UK','UNITED KINGDOM') THEN 'GB'
                 WHEN country_text IN ('DE','GERMANY') THEN 'DE'
                 WHEN country_text IN ('AE','UAE','UNITED ARAB EMIRATES') THEN 'AE' END AS country
        FROM normalized n
    ), validated AS (
        SELECT c.*,
          CASE WHEN lead_id IS NULL THEN 'Missing lead ID'
               WHEN email IS NULL AND phone IS NULL THEN 'No usable email or phone'
               WHEN created_date IS NULL THEN 'Invalid capture date'
               WHEN created_date > p_today THEN 'Future capture date'
               WHEN COALESCE(lead_status,'') NOT IN ('New','Working','Qualified','Converted','Lost','Disqualified')
                   THEN 'Invalid lead status' END AS problem
        FROM cleaned c
    )
    SELECT v.*, CASE WHEN problem IS NOT NULL THEN problem
                WHEN ROW_NUMBER() OVER (PARTITION BY lead_id ORDER BY problem IS NOT NULL,record_number) > 1
                THEN 'Repeated lead ID' END AS reason
    FROM validated v;

    -- The earliest capture owns the history. A missing email never matches another lead.
    CREATE TEMPORARY TABLE matched AS
    SELECT c.*, FIRST_VALUE(lead_id) OVER (
        PARTITION BY COALESCE(email, CONCAT('id:',lead_id)) ORDER BY created_date, lead_id
    ) AS canonical_id
    FROM checked_leads c WHERE reason IS NULL;

    -- Sorting by "phone IS NULL" puts valid numbers first. Apply the same idea
    -- to other optional fields, keeping the first source and status.
    INSERT INTO leads
    WITH filled AS (
        SELECT m.*,
          FIRST_VALUE(phone) OVER (PARTITION BY canonical_id ORDER BY phone IS NULL,created_date,lead_id) AS best_phone,
          FIRST_VALUE(company) OVER (PARTITION BY canonical_id ORDER BY company IS NULL,created_date,lead_id) AS best_company,
          FIRST_VALUE(company_size) OVER (PARTITION BY canonical_id ORDER BY company_size IS NULL,created_date,lead_id) AS best_size,
          FIRST_VALUE(industry) OVER (PARTITION BY canonical_id ORDER BY industry IS NULL,created_date,lead_id) AS best_industry,
          FIRST_VALUE(country) OVER (PARTITION BY canonical_id ORDER BY country IS NULL,created_date,lead_id) AS best_country,
          FIRST_VALUE(owner) OVER (PARTITION BY canonical_id ORDER BY owner IS NULL,created_date,lead_id) AS best_owner
        FROM matched m
    )
    SELECT lead_id, first_name, last_name, email, best_phone, best_company, best_size, best_industry,
           best_country, source, lead_status, created_date, best_owner
    FROM filled WHERE canonical_id = lead_id;

    -- L9008 and L0050 both map to L0050 in the supplied file.
    INSERT INTO lead_map SELECT lead_id, canonical_id FROM matched;

    INSERT INTO rejects
    SELECT 'leads.csv', record_number, lead_id, reason, raw_json FROM checked_leads WHERE reason IS NOT NULL;
    INSERT INTO rejects
    SELECT 'leads.csv', record_number, lead_id, CONCAT('Duplicate email merged into ', canonical_id), raw_json
    FROM matched WHERE lead_id <> canonical_id;
    INSERT INTO warnings_log
    SELECT 'leads.csv', record_number, lead_id,
           CONCAT_WS(', ', IF(mail <> '' AND email IS NULL,'Invalid email cleared',NULL),
             IF(original_phone <> '' AND phone IS NULL,'Invalid phone cleared',NULL),
             IF(country_text <> '' AND country IS NULL,'Unknown country cleared',NULL),
             IF(size_text IS NOT NULL AND company_size IS NULL,'Invalid size cleared',NULL)) AS issue
    FROM matched HAVING issue <> '';
END$$

-- 2. Attach activities, deals, orders and tickets
CREATE PROCEDURE clean_events(IN p_today DATE)
BEGIN
    -- All four event types use the same ID map. Only open deals can have a future close date.
    CREATE TEMPORARY TABLE checked_events AS
    WITH normalized AS (
        SELECT source_file, ROW_NUMBER() OVER (PARTITION BY source_file ORDER BY seq) + 1 AS record_number,
               TRIM(record_id) AS record_id, TRIM(source_lead_id) AS source_lead_id,
               crm_date(event_text) AS event_date, crm_date(end_text) AS contract_end_date,
               LOWER(TRIM(activity_type)) AS activity_type,
               CASE LOWER(TRIM(stage)) WHEN 'qualification' THEN 'Qualification'
                    WHEN 'proposal' THEN 'Proposal' WHEN 'negotiation' THEN 'Negotiation'
                    WHEN 'closed won' THEN 'Closed Won' WHEN 'closed lost' THEN 'Closed Lost' END AS stage,
               crm_cents(amount) AS amount_cents,
               crm_word(status) AS status,
               crm_word(severity) AS severity,
               raw_json
        FROM raw_events
    ), validated AS (
        SELECT n.*, m.lead_id,
          CASE WHEN NULLIF(n.record_id,'') IS NULL THEN 'Missing record ID'
               WHEN m.lead_id IS NULL AND n.source_lead_id IN (SELECT lead_id FROM checked_leads)
                    THEN 'The linked lead was rejected'
               WHEN m.lead_id IS NULL THEN 'Lead ID is missing or was not found'
               WHEN event_date IS NULL THEN 'Invalid event date'
               WHEN source_file = 'opportunities.csv' AND stage IS NULL THEN 'Invalid opportunity stage'
               WHEN event_date > p_today AND COALESCE(stage,'') NOT IN ('Qualification','Proposal','Negotiation')
                    THEN 'Future event date'
               WHEN source_file IN ('orders.csv','opportunities.csv') AND COALESCE(amount_cents,0) <= 0
                    THEN 'Invalid or nonpositive amount'
               WHEN source_file = 'orders.csv' AND (contract_end_date IS NULL OR contract_end_date < event_date)
                    THEN 'Invalid contract end date'
               WHEN source_file = 'activities.csv' AND w.activity_type IS NULL THEN 'Unknown activity type'
               WHEN source_file = 'tickets.csv' AND COALESCE(status,'') NOT IN ('Open','Pending','Escalated','Closed')
                    THEN 'Invalid ticket status'
               WHEN source_file = 'tickets.csv' AND COALESCE(severity,'') NOT IN ('Low','Medium','High')
                    THEN 'Invalid severity' END AS problem
        FROM normalized n
        LEFT JOIN lead_map m USING (source_lead_id)
        LEFT JOIN activity_weights w USING (activity_type)
    )
    SELECT v.*, CASE WHEN problem IS NOT NULL THEN problem
                WHEN ROW_NUMBER() OVER (PARTITION BY source_file,record_id ORDER BY problem IS NOT NULL,record_number) > 1
                THEN 'Repeated record ID' END AS reason
    FROM validated v;

    INSERT INTO rejects
    SELECT source_file, record_number, record_id, reason, raw_json FROM checked_events WHERE reason IS NOT NULL;
    INSERT INTO warnings_log
    SELECT source_file, record_number, record_id, 'Event happened before the lead was added'
    FROM checked_events JOIN leads USING (lead_id) WHERE reason IS NULL AND event_date < created_date;

    -- Keep only valid rows, with both the original and the merged lead ID.
    INSERT INTO activities
    SELECT record_id, lead_id, source_lead_id, activity_type, event_date
    FROM checked_events WHERE source_file='activities.csv' AND reason IS NULL;
    INSERT INTO opportunities
    SELECT record_id, lead_id, source_lead_id, stage, amount_cents, event_date
    FROM checked_events WHERE source_file='opportunities.csv' AND reason IS NULL;
    INSERT INTO orders
    SELECT record_id, lead_id, source_lead_id, event_date, amount_cents, contract_end_date
    FROM checked_events WHERE source_file='orders.csv' AND reason IS NULL;
    INSERT INTO tickets
    SELECT record_id, lead_id, source_lead_id, event_date, status, severity
    FROM checked_events WHERE source_file='tickets.csv' AND reason IS NULL;
END$$

-- 3. Calculate the score and purchase history for each person
CREATE PROCEDURE summarize_leads(IN p_today DATE)
BEGIN
    -- Summarize each table first. Two tickets on one order must never double its value.
    CREATE TEMPORARY TABLE lead_summary AS
    -- E.g. two forms, two visits and an email open give 15 + 15 + 3 + 3 + 1 = 37.
    WITH engagement AS (
        SELECT lead_id, MAX(activity_date) AS last_activity,
               SUM(IF(DATEDIFF(p_today,activity_date) BETWEEN 0 AND score_days - 1, points, 0)) AS score
        FROM activities JOIN activity_weights USING (activity_type) CROSS JOIN settings
        GROUP BY lead_id
    ), purchases AS (
        SELECT lead_id, MIN(order_date) AS first_order, MAX(contract_end_date) AS contract_end,
               SUM(amount_cents) AS ltv_cents
        FROM orders GROUP BY lead_id
    ), deals AS (
        SELECT lead_id, MAX(IF(stage IN ('Qualification','Proposal','Negotiation'),amount_cents,0)) AS open_deal_cents,
               MAX(stage = 'Closed Lost') AS closed_lost
        FROM opportunities GROUP BY lead_id
    ), unresolved AS (
        -- Keep the most urgent ticket. Break ties by oldest first.
        SELECT lead_id, ticket_id, status, severity,
               ROW_NUMBER() OVER (PARTITION BY lead_id ORDER BY (status = 'Escalated') DESC,
                   (severity = 'High') DESC, (severity = 'Medium') DESC, opened_date, ticket_id) AS urgency
        FROM tickets WHERE status <> 'Closed'
    )
    SELECT l.lead_id, l.lead_status, l.company_size, COALESCE(e.score, 0) AS score,
           DATEDIFF(p_today, GREATEST(l.created_date, COALESCE(e.last_activity, l.created_date))) AS idle_days,
           DATEDIFF(p_today, p.first_order) AS customer_days, p.contract_end,
           DATEDIFF(p.contract_end, p_today) AS days_to_end, COALESCE(p.ltv_cents,0) AS ltv_cents,
           COALESCE(d.open_deal_cents,0) AS open_deal_cents, COALESCE(d.closed_lost,0) AS closed_lost,
           t.ticket_id, t.status, t.severity
    FROM leads l
    LEFT JOIN engagement e ON l.lead_id = e.lead_id
    LEFT JOIN purchases p ON l.lead_id = p.lead_id
    LEFT JOIN deals d ON l.lead_id = d.lead_id
    LEFT JOIN unresolved t ON l.lead_id = t.lead_id AND t.urgency = 1;
END$$

-- 4. Assign each person to one team
CREATE PROCEDURE route_leads(IN p_today DATE)
BEGIN
    -- Read the stage rules from top to bottom. The first match wins.
    INSERT INTO lifecycle
    WITH classified AS (
        SELECT f.*, s.*,
            coalesce(days_to_end BETWEEN 0 AND renewal_days, false) AS due,
            coalesce(days_to_end BETWEEN 0 AND urgent_days, false) AS urgent_renewal,
            CASE WHEN company_size >= enterprise_size OR open_deal_cents >= enterprise_cents
                 THEN 'Enterprise Sales' ELSE 'Inside Sales' END AS sales_team,

            -- Support comes before subscription work, which comes before sales.
            CASE WHEN ticket_id IS NOT NULL THEN 'Support'
                 WHEN days_to_end < 0 THEN 'Lapsed'
                 WHEN days_to_end BETWEEN 0 AND renewal_days THEN 'Renewal'
                 WHEN customer_days < onboarding_days THEN 'Onboarding'
                 WHEN customer_days IS NOT NULL THEN 'Active'
                 WHEN lead_status = 'Disqualified' THEN 'Disqualified'
                 WHEN open_deal_cents > 0 THEN 'Opportunity'
                 WHEN lead_status = 'Lost' OR closed_lost THEN 'Lost'
                 WHEN idle_days >= dormant_days THEN 'Dormant'
                 WHEN lead_status = 'Qualified' OR score >= sql_threshold THEN 'SQL'
                 WHEN score >= mql_threshold THEN 'MQL'
                 ELSE 'Subscriber' END AS stage
        FROM lead_summary f CROSS JOIN settings s
    )
    -- Once the stage is known, choose the team, urgency and action.
    SELECT lead_id, p_today, rule_version, stage,
           CASE WHEN stage = 'Support' THEN 'Service'
                WHEN stage = 'Lapsed' THEN 'Win-back'
                WHEN stage = 'Renewal' THEN 'Renewals'
                WHEN stage = 'Onboarding' THEN 'Customer Success (Onboarding)'
                WHEN stage = 'Active' THEN 'Account Management'
                WHEN stage IN ('SQL','Opportunity') THEN sales_team
                WHEN stage IN ('Lost','Dormant') THEN 'Reactivation'
                ELSE 'Marketing Nurture' END AS team,
           -- P1 is due today, P2 within two business days and P3 this week.
           CASE WHEN stage = 'Support' AND (severity = 'High' OR status = 'Escalated' OR urgent_renewal) THEN 'P1'
                WHEN stage = 'Renewal' AND urgent_renewal THEN 'P1'
                WHEN stage IN ('SQL','Opportunity') THEN 'P1'
                WHEN stage IN ('Support','Lapsed','Renewal','Onboarding','MQL') THEN 'P2'
                ELSE 'P3' END AS priority,
           CASE stage
               WHEN 'Support' THEN CONCAT('Resolve ', ticket_id, ' (', severity, ', ', status, ').',
                    IF(due, CONCAT(' Renewal due ', contract_end, '.'), ''))
               WHEN 'Lapsed' THEN CONCAT('Contract ended ', contract_end, '. Ask about returning.')
               WHEN 'Renewal' THEN CONCAT('Confirm renewal by ', contract_end, '.')
               WHEN 'Onboarding' THEN CONCAT('Check setup after first order on ',
                                               DATE_SUB(p_today, INTERVAL customer_days DAY), '.')
               WHEN 'Active' THEN CONCAT('Review usage before ', contract_end, '.')
               WHEN 'Disqualified' THEN 'Do not contact. Review the exclusion.'
               WHEN 'Opportunity' THEN CONCAT('Follow up on the $', FORMAT(open_deal_cents / 100, 2), ' deal.')
               WHEN 'Lost' THEN 'Review why the deal was lost before contacting again.'
               WHEN 'Dormant' THEN CONCAT('Check interest after ', idle_days, ' days of inactivity.')
               WHEN 'SQL' THEN IF(lead_status = 'Qualified', 'Qualified lead. Follow up today.',
                                  CONCAT('Score ', score, ' reached the sales threshold. Follow up today.'))
               WHEN 'MQL' THEN 'Recent activity shows interest. Send a follow-up.'
               WHEN 'Subscriber' THEN 'Low activity. Wait for more interest.'
           END AS reason,
           score, idle_days, ltv_cents, contract_end, due AS in_renewal_window,
           (customer_days IS NOT NULL OR stage IN ('SQL','Opportunity')) AS sql_or_better
    FROM classified;
END$$

-- Run all four steps and check the totals before saving.
CREATE PROCEDURE refresh_crm(IN p_today DATE)
BEGIN
    DECLARE old_safe INT DEFAULT 1;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET SESSION sql_safe_updates = old_safe;
        RESIGNAL;
    END;
    SET old_safe = @@SESSION.sql_safe_updates;
    IF p_today IS NULL OR (SELECT COUNT(*) FROM settings) <> 1 OR
       EXISTS (SELECT 1 FROM settings WHERE mql_threshold >= sql_threshold
               OR urgent_days > renewal_days OR score_days < 1) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Check the run date and rule settings';
    END IF;

    DROP TEMPORARY TABLE IF EXISTS checked_leads, matched, checked_events, lead_summary;
    SET SESSION sql_safe_updates = 0;
    START TRANSACTION WITH CONSISTENT SNAPSHOT;
    -- DELETE is transactional in InnoDB. A failed run restores the prior snapshot.
    DELETE FROM lifecycle;
    DELETE FROM activities;
    DELETE FROM opportunities;
    DELETE FROM orders;
    DELETE FROM tickets;
    DELETE FROM lead_map;
    DELETE FROM leads;
    DELETE FROM rejects;
    DELETE FROM warnings_log;
    DELETE FROM row_counts;

    -- The four steps above run together or roll back together.
    CALL clean_leads(p_today);
    CALL clean_events(p_today);
    CALL summarize_leads(p_today);
    CALL route_leads(p_today);

    -- Every input row must be either kept or listed in rejects.
    INSERT INTO row_counts
    WITH totals AS (
        SELECT 'leads.csv' AS source_file, (SELECT COUNT(*) FROM raw_leads) AS extracted,
               (SELECT COUNT(*) FROM leads) AS kept
        UNION ALL SELECT 'activities.csv',(SELECT COUNT(*) FROM raw_activities),(SELECT COUNT(*) FROM activities)
        UNION ALL SELECT 'opportunities.csv',(SELECT COUNT(*) FROM raw_opportunities),(SELECT COUNT(*) FROM opportunities)
        UNION ALL SELECT 'orders.csv',(SELECT COUNT(*) FROM raw_orders),(SELECT COUNT(*) FROM orders)
        UNION ALL SELECT 'tickets.csv',(SELECT COUNT(*) FROM raw_tickets),(SELECT COUNT(*) FROM tickets)
    )
    SELECT t.*, (SELECT COUNT(*) FROM rejects r WHERE r.source_file = t.source_file),
                (SELECT COUNT(*) FROM warnings_log w WHERE w.source_file = t.source_file)
    FROM totals t;
    IF EXISTS (SELECT 1 FROM row_counts WHERE kept + excluded <> extracted)
       OR NOT EXISTS (SELECT 1 FROM leads)
       OR (SELECT COUNT(*) FROM lifecycle) <> (SELECT COUNT(*) FROM leads) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Input reconciliation or routing failed';
    END IF;
    COMMIT;
    SET SESSION sql_safe_updates = old_safe;
    SELECT * FROM row_counts ORDER BY source_file;
    SELECT (SELECT COUNT(*) FROM lead_map) AS mapped_ids, (SELECT COUNT(*) FROM lead_summary) AS scored,
           (SELECT COUNT(*) FROM lifecycle) AS routed, (SELECT COUNT(*) FROM rejects) AS excluded,
           (SELECT COUNT(*) FROM warnings_log) AS flagged;
    SELECT team, COUNT(*) AS queue_size FROM lifecycle GROUP BY team ORDER BY team;
    DROP TEMPORARY TABLE checked_leads, matched, checked_events, lead_summary;
END$$
DELIMITER ;

-- The queues show what each team needs. The lead_map table keeps the original IDs.
CREATE OR REPLACE VIEW work_queue AS
SELECT c.priority, c.lead_id, CONCAT_WS(' ', l.first_name, l.last_name) AS full_name,
       c.stage, c.reason, c.team, c.score, l.company,
       IF(l.lead_status = 'Disqualified', NULL, l.email) AS email,
       IF(l.lead_status = 'Disqualified', NULL, l.phone) AS phone
FROM lifecycle c JOIN leads l USING (lead_id)
ORDER BY c.priority, c.in_renewal_window DESC, c.contract_end IS NULL,
         c.contract_end, c.score DESC, c.ltv_cents DESC, c.lead_id;

CALL refresh_crm('2026-11-16');
