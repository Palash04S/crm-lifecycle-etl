SET NAMES utf8mb4;
USE crm_lifecycle_assignment;
START TRANSACTION;
DELETE FROM raw_leads WHERE seq > 0;
LOAD DATA LOCAL INFILE 'data/raw/leads.csv'
INTO TABLE raw_leads CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY '"'
LINES TERMINATED BY '\n' IGNORE 1 LINES
(lead_id, first_name, last_name, email, phone, company, company_size, industry, country, source, lead_status, created_date, @last_field)
SET owner = TRIM(TRAILING '\r' FROM @last_field);

DELETE FROM raw_activities WHERE seq > 0;
LOAD DATA LOCAL INFILE 'data/raw/activities.csv'
INTO TABLE raw_activities CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY '"'
LINES TERMINATED BY '\n' IGNORE 1 LINES
(activity_id, lead_id, activity_type, @last_field)
SET activity_date = TRIM(TRAILING '\r' FROM @last_field);

DELETE FROM raw_opportunities WHERE seq > 0;
LOAD DATA LOCAL INFILE 'data/raw/opportunities.csv'
INTO TABLE raw_opportunities CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY '"'
LINES TERMINATED BY '\n' IGNORE 1 LINES
(opp_id, lead_id, stage, amount, @last_field)
SET close_date = TRIM(TRAILING '\r' FROM @last_field);

DELETE FROM raw_orders WHERE seq > 0;
LOAD DATA LOCAL INFILE 'data/raw/orders.csv'
INTO TABLE raw_orders CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY '"'
LINES TERMINATED BY '\n' IGNORE 1 LINES
(order_id, lead_id, order_date, amount, @last_field)
SET contract_end_date = TRIM(TRAILING '\r' FROM @last_field);

DELETE FROM raw_tickets WHERE seq > 0;
LOAD DATA LOCAL INFILE 'data/raw/tickets.csv'
INTO TABLE raw_tickets CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY '"'
LINES TERMINATED BY '\n' IGNORE 1 LINES
(ticket_id, lead_id, opened_date, status, @last_field)
SET severity = TRIM(TRAILING '\r' FROM @last_field);

COMMIT;
SELECT (SELECT COUNT(*) FROM raw_leads) AS leads,
       (SELECT COUNT(*) FROM raw_activities) AS activities,
       (SELECT COUNT(*) FROM raw_opportunities) AS opportunities,
       (SELECT COUNT(*) FROM raw_orders) AS orders,
       (SELECT COUNT(*) FROM raw_tickets) AS tickets;
