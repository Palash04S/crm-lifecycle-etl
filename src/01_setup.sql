SET NAMES utf8mb4;
CREATE DATABASE IF NOT EXISTS crm_lifecycle_assignment
    CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_as_cs;
USE crm_lifecycle_assignment;

-- Keep raw fields as text. seq preserves file order across a reload.
CREATE TABLE IF NOT EXISTS raw_leads (
    seq BIGINT AUTO_INCREMENT PRIMARY KEY,
    lead_id TEXT,
    first_name TEXT,
    last_name TEXT,
    email TEXT,
    phone TEXT,
    company TEXT,
    company_size TEXT,
    industry TEXT,
    country TEXT,
    source TEXT,
    lead_status TEXT,
    created_date TEXT,
    owner TEXT
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS raw_activities (
    seq BIGINT AUTO_INCREMENT PRIMARY KEY,
    activity_id TEXT,
    lead_id TEXT,
    activity_type TEXT,
    activity_date TEXT
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS raw_opportunities (
    seq BIGINT AUTO_INCREMENT PRIMARY KEY,
    opp_id TEXT,
    lead_id TEXT,
    stage TEXT,
    amount TEXT,
    close_date TEXT
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS raw_orders (
    seq BIGINT AUTO_INCREMENT PRIMARY KEY,
    order_id TEXT,
    lead_id TEXT,
    order_date TEXT,
    amount TEXT,
    contract_end_date TEXT
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS raw_tickets (
    seq BIGINT AUTO_INCREMENT PRIMARY KEY,
    ticket_id TEXT,
    lead_id TEXT,
    opened_date TEXT,
    status TEXT,
    severity TEXT
) ENGINE=InnoDB;

-- The pipeline reads these thresholds and scores on each run.
CREATE TABLE IF NOT EXISTS settings (
    singleton TINYINT PRIMARY KEY CHECK (singleton = 1),
    rule_version VARCHAR(24), score_days INT, mql_threshold INT, sql_threshold INT,
    enterprise_size INT, enterprise_cents BIGINT, dormant_days INT,
    onboarding_days INT, renewal_days INT, urgent_days INT
) ENGINE=InnoDB;
INSERT INTO settings
SELECT 1, 'v1', 30, 25, 60, 500, 5000000, 90, 30, 60, 14
WHERE NOT EXISTS (SELECT 1 FROM settings);

CREATE TABLE IF NOT EXISTS activity_weights (
    activity_type VARCHAR(40) PRIMARY KEY, points INT NOT NULL
) ENGINE=InnoDB;
INSERT IGNORE INTO activity_weights (activity_type, points) VALUES
    ('email_open', 1),
    ('web_visit', 3),
    ('call', 10),
    ('form_submit', 15),
    ('meeting', 30),
    ('demo_request', 60);

-- One row per person. The map connects every original ID to that person.
CREATE TABLE IF NOT EXISTS leads (
    lead_id VARCHAR(64) PRIMARY KEY, first_name VARCHAR(120), last_name VARCHAR(120),
    email VARCHAR(255) UNIQUE, phone VARCHAR(20), company VARCHAR(255), company_size INT,
    industry VARCHAR(120), country CHAR(2), source VARCHAR(120), lead_status VARCHAR(24),
    created_date DATE NOT NULL, owner VARCHAR(120),
    CHECK (email IS NOT NULL OR phone IS NOT NULL)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS lead_map (
    source_lead_id VARCHAR(64) PRIMARY KEY, lead_id VARCHAR(64) NOT NULL,
    UNIQUE (source_lead_id, lead_id), FOREIGN KEY (lead_id) REFERENCES leads(lead_id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS activities (
    activity_id VARCHAR(64) PRIMARY KEY, lead_id VARCHAR(64) NOT NULL,
    source_lead_id VARCHAR(64) NOT NULL, activity_type VARCHAR(40), activity_date DATE,
    FOREIGN KEY (source_lead_id,lead_id) REFERENCES lead_map(source_lead_id,lead_id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS opportunities (
    opp_id VARCHAR(64) PRIMARY KEY, lead_id VARCHAR(64) NOT NULL, source_lead_id VARCHAR(64) NOT NULL,
    stage VARCHAR(24), amount_cents BIGINT NOT NULL CHECK (amount_cents > 0), close_date DATE,
    FOREIGN KEY (source_lead_id,lead_id) REFERENCES lead_map(source_lead_id,lead_id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS orders (
    order_id VARCHAR(64) PRIMARY KEY, lead_id VARCHAR(64) NOT NULL, source_lead_id VARCHAR(64) NOT NULL,
    order_date DATE, amount_cents BIGINT NOT NULL CHECK (amount_cents > 0), contract_end_date DATE,
    CHECK (contract_end_date >= order_date),
    FOREIGN KEY (source_lead_id,lead_id) REFERENCES lead_map(source_lead_id,lead_id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS tickets (
    ticket_id VARCHAR(64) PRIMARY KEY, lead_id VARCHAR(64) NOT NULL, source_lead_id VARCHAR(64) NOT NULL,
    opened_date DATE, status VARCHAR(24), severity VARCHAR(24),
    FOREIGN KEY (source_lead_id,lead_id) REFERENCES lead_map(source_lead_id,lead_id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS lifecycle (
    lead_id VARCHAR(64) PRIMARY KEY, as_of DATE NOT NULL, rule_version VARCHAR(24) NOT NULL,
    stage VARCHAR(32) NOT NULL, team VARCHAR(64) NOT NULL, priority CHAR(2) NOT NULL,
    reason VARCHAR(500) NOT NULL, score INT NOT NULL, idle_days INT, ltv_cents BIGINT,
    contract_end DATE, in_renewal_window BOOLEAN NOT NULL, sql_or_better BOOLEAN NOT NULL,
    FOREIGN KEY (lead_id) REFERENCES leads(lead_id), CHECK (priority IN ('P1','P2','P3'))
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS rejects (
    source_file VARCHAR(40), record_number INT, record_id VARCHAR(255), reason VARCHAR(255) NOT NULL,
    raw_json JSON NOT NULL, PRIMARY KEY (source_file,record_number)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS warnings_log (
    source_file VARCHAR(40), record_number INT, record_id VARCHAR(255), reason VARCHAR(255) NOT NULL,
    PRIMARY KEY (source_file,record_number)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS row_counts (
    source_file VARCHAR(40) PRIMARY KEY, extracted INT, kept INT, excluded INT, flagged INT
) ENGINE=InnoDB;

-- Normalize the three source date formats, checking calendar validity before casting.
DROP FUNCTION IF EXISTS crm_date;
DELIMITER $$
CREATE FUNCTION crm_date(s TEXT) RETURNS DATE DETERMINISTIC NO SQL
BEGIN
    DECLARE iso VARCHAR(10);
    DECLARE mon INT;
    SET s = TRIM(s);
    IF s REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN
        SET iso = s;
    ELSEIF s REGEXP '^[0-9]{2}/[0-9]{2}/[0-9]{4}$' THEN
        SET iso = CONCAT(RIGHT(s,4), '-', SUBSTRING(s,4,2), '-', LEFT(s,2));
    ELSEIF s REGEXP '^[0-9]{2}-[A-Za-z]{3}-[0-9]{4}$' THEN
        SET mon = FIELD(LOWER(SUBSTRING(s,4,3)), 'jan','feb','mar','apr','may','jun',
                        'jul','aug','sep','oct','nov','dec');
        SET iso = CONCAT(RIGHT(s,4), '-', LPAD(mon,2,'0'), '-', LEFT(s,2));
    ELSE
        RETURN NULL;
    END IF;
    IF LEFT(iso,4) < '1000' OR SUBSTRING(iso,6,2) NOT BETWEEN '01' AND '12' THEN
        RETURN NULL;
    END IF;
    IF RIGHT(iso,2) + 0 NOT BETWEEN 1 AND DAY(LAST_DAY(CONCAT(LEFT(iso,8),'01'))) THEN
        RETURN NULL;
    END IF;
    RETURN CAST(iso AS DATE);
END$$
DELIMITER ;

-- All four child files share a parent map and validation rules.
CREATE OR REPLACE VIEW raw_events AS
SELECT 'activities.csv' AS source_file, seq, activity_id AS record_id, lead_id AS source_lead_id,
       activity_date AS event_text, activity_type, NULL AS stage, NULL AS amount,
       NULL AS end_text, NULL AS status, NULL AS severity,
       JSON_OBJECT('activity_id',activity_id,'lead_id',lead_id,'activity_date',activity_date,
                   'activity_type',activity_type) AS raw_json
FROM raw_activities
UNION ALL
SELECT 'opportunities.csv', seq, opp_id, lead_id, close_date, NULL, stage, amount, NULL, NULL, NULL,
       JSON_OBJECT('opp_id',opp_id,'lead_id',lead_id,'close_date',close_date,'stage',stage,'amount',amount)
FROM raw_opportunities
UNION ALL
SELECT 'orders.csv', seq, order_id, lead_id, order_date, NULL, NULL, amount, contract_end_date, NULL, NULL,
       JSON_OBJECT('order_id',order_id,'lead_id',lead_id,'order_date',order_date,
                   'contract_end_date',contract_end_date,'amount',amount)
FROM raw_orders
UNION ALL
SELECT 'tickets.csv', seq, ticket_id, lead_id, opened_date, NULL, NULL, NULL, NULL, status, severity,
       JSON_OBJECT('ticket_id',ticket_id,'lead_id',lead_id,'opened_date',opened_date,
                   'status',status,'severity',severity)
FROM raw_tickets;


-- These helpers keep the cleaning queries readable.
DROP FUNCTION IF EXISTS crm_word;
DROP FUNCTION IF EXISTS crm_cents;
DELIMITER $$
CREATE FUNCTION crm_word(s TEXT) RETURNS TEXT DETERMINISTIC NO SQL
BEGIN
    SET s = TRIM(s);
    RETURN CONCAT(UPPER(LEFT(s,1)), LOWER(SUBSTRING(s,2)));
END$$

-- Accept plain amounts and values like $12,345.67. Store money as whole cents.
CREATE FUNCTION crm_cents(s TEXT) RETURNS BIGINT DETERMINISTIC NO SQL
BEGIN
    SET s = TRIM(s);
    IF s NOT REGEXP '^[$]?([0-9]+|[0-9]{1,3}(,[0-9]{3})+)([.][0-9]{1,2})?$' THEN
        RETURN NULL;
    END IF;
    SET s = REPLACE(REPLACE(s, '$', ''), ',', '');
    IF LENGTH(SUBSTRING_INDEX(s, '.', 1)) > 16 THEN
        RETURN NULL;
    END IF;
    RETURN CAST(s AS DECIMAL(18,2)) * 100;
END$$
DELIMITER ;
