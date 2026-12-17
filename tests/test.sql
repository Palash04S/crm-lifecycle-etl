-- Run after 03_pipeline.sql using the supplied data and v1 settings.
USE crm_lifecycle_assignment;
DROP PROCEDURE IF EXISTS test_crm;
DELIMITER $$
CREATE PROCEDURE test_crm()
BEGIN
    DROP TEMPORARY TABLE IF EXISTS test_results;
    CREATE TEMPORARY TABLE test_results (
        test_name VARCHAR(100) PRIMARY KEY, passed BOOLEAN NOT NULL
    );
    INSERT INTO test_results VALUES
    ('Mixed dates and invalid calendar day',
       crm_date('03/04/2026') = '2026-04-03' AND crm_date('16-Nov-2026') = '2026-11-16'
       AND crm_date('2026-02-30') IS NULL),
    ('Reconciliation',
       (SELECT SUM(extracted) FROM row_counts) = 1471 AND (SELECT SUM(kept) FROM row_counts) = 1428
       AND (SELECT COUNT(*) FROM rejects WHERE reason <> '') = 43),
    ('Contact validation',
       (SELECT COUNT(*) FROM rejects WHERE reason = 'No usable email or phone') = 9
       AND (SELECT COUNT(*) FROM warnings_log WHERE reason = 'Invalid phone cleared') = 66
       AND (SELECT COUNT(*) FROM leads WHERE phone = '12345' OR country NOT IN ('US','GB','IN','AE','DE')) = 0),
    ('Email normalization and canonical IDs',
       (SELECT COUNT(*) FROM lead_map WHERE source_lead_id <> lead_id) = 10
       AND EXISTS (SELECT 1 FROM lead_map WHERE source_lead_id = 'L9008' AND lead_id = 'L0050')),
    ('Duplicate activity IDs and future events',
       (SELECT COUNT(*) FROM activities) = 942
       AND (SELECT COUNT(*) FROM rejects WHERE reason = 'Repeated record ID') = 6
       AND (SELECT COUNT(*) FROM rejects WHERE reason = 'Future event date') = 4
       AND NOT EXISTS (SELECT 1 FROM activities WHERE activity_date > '2026-11-16')),
    ('Future opportunity forecasts allowed',
       (SELECT COUNT(*) FROM opportunities WHERE close_date > '2026-11-16') = 23),
    ('Child reattachment and scoring',
       (SELECT COUNT(*) FROM activities WHERE source_lead_id <> lead_id) = 20
       AND EXISTS (SELECT 1 FROM lifecycle WHERE lead_id = 'L0050' AND score = 37 AND stage = 'MQL')),
    ('Every lead has one complete route',
       (SELECT COUNT(DISTINCT lead_id) FROM lifecycle WHERE reason <> '' AND as_of = '2026-11-16') = 240
       AND (SELECT COUNT(*) FROM work_queue) = 240
       AND (SELECT COUNT(DISTINCT team) FROM work_queue) = 9),
    ('Support overrides renewal',
       EXISTS (SELECT 1 FROM lifecycle WHERE lead_id = 'L0139' AND team = 'Service'
               AND priority = 'P1' AND in_renewal_window = 1)),
    ('Escalation overrides expiry',
       EXISTS (SELECT 1 FROM lifecycle WHERE lead_id = 'L0133' AND team = 'Service'
               AND contract_end < as_of AND priority = 'P1')),
    ('Renewal urgency',
       EXISTS (SELECT 1 FROM lifecycle WHERE lead_id = 'L0066' AND team = 'Renewals' AND priority = 'P1')
       AND EXISTS (SELECT 1 FROM lifecycle WHERE lead_id = 'L0019' AND team = 'Renewals' AND priority = 'P2')),
    ('Repeat orders do not multiply lifetime purchases',
       EXISTS (SELECT 1 FROM lifecycle WHERE lead_id = 'L0103' AND ltv_cents = 4800000)),
    ('Renewal exposure across owners',
       (SELECT SUM(ltv_cents) FROM lifecycle WHERE in_renewal_window = 1) = 42300000
       AND (SELECT SUM(ltv_cents) FROM lifecycle WHERE in_renewal_window = 1 AND team = 'Service') = 13700000),
    ('Suppression',
       (SELECT COUNT(*) FROM work_queue WHERE stage = 'Disqualified' AND email IS NULL AND phone IS NULL) = 11),
    ('Sales split',
       (SELECT COUNT(*) FROM lifecycle WHERE team = 'Enterprise Sales') = 15
       AND (SELECT COUNT(*) FROM lifecycle WHERE team = 'Inside Sales') = 34),
    ('Sales and nurture thresholds',
       EXISTS (SELECT 1 FROM lifecycle WHERE score = 24 AND stage = 'Subscriber')
       AND EXISTS (SELECT 1 FROM lifecycle WHERE score = 25 AND stage = 'MQL')
       AND EXISTS (SELECT 1 FROM lifecycle WHERE score < 60 AND stage = 'SQL')),
    ('Stages and service coverage',
       (SELECT COUNT(DISTINCT stage) FROM lifecycle) = 12
       AND NOT EXISTS (SELECT 1 FROM tickets JOIN lifecycle USING (lead_id)
                       WHERE status <> 'Closed' AND team <> 'Service'));

    SELECT test_name, IF(passed,'PASS','FAIL') AS result FROM test_results ORDER BY test_name;
    IF EXISTS (SELECT 1 FROM test_results WHERE NOT passed) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'CRM test failed. See the result grid.';
    END IF;
    SELECT COUNT(*) AS tests_passed FROM test_results;
    DROP TEMPORARY TABLE test_results;
END$$
DELIMITER ;
CALL test_crm();
