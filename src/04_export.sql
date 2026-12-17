SET NAMES utf8mb4;
USE crm_lifecycle_assignment;

-- Row zero is the header, so a team with no work still gets a valid file.
CREATE OR REPLACE VIEW queue_export AS
SELECT 0 AS pos, 'priority' AS priority, 'lead_id' AS lead_id, 'full_name' AS full_name,
       'stage' AS stage, 'reason' AS reason, 'team' AS team, 'score' AS score,
       'company' AS company, 'email' AS email, 'phone' AS phone
UNION ALL
SELECT ROW_NUMBER() OVER (PARTITION BY q.team ORDER BY q.priority, c.in_renewal_window DESC,
           c.contract_end IS NULL, c.contract_end, q.score DESC, c.ltv_cents DESC, q.lead_id),
       q.priority, q.lead_id, q.full_name, q.stage, q.reason, q.team, q.score,
       COALESCE(q.company,''), COALESCE(q.email,''), COALESCE(q.phone,'')
FROM work_queue q JOIN lifecycle c USING (lead_id);

-- The file and row number identify the original record. Full reject data stays in MySQL.
CREATE OR REPLACE VIEW audit_export AS
SELECT 'header' AS kind, 0 AS pos, 'source_file' AS source_file,
       'record_number' AS record_number, 'record_id' AS record_id, 'reason' AS reason
UNION ALL
SELECT 'rejects', ROW_NUMBER() OVER (ORDER BY source_file, record_number),
       source_file, record_number, COALESCE(record_id,''), reason FROM rejects
UNION ALL
SELECT 'warnings', ROW_NUMBER() OVER (ORDER BY source_file, record_number),
       source_file, record_number, record_id, reason FROM warnings_log;

DROP PROCEDURE IF EXISTS export_crm;
DELIMITER $$
CREATE PROCEDURE export_crm()
SQL SECURITY INVOKER
BEGIN
    DECLARE finished BOOLEAN DEFAULT FALSE;
    DECLARE file_name VARCHAR(50);
    DECLARE team_name VARCHAR(60);
    DECLARE prefix_path TEXT;
    DECLARE files CURSOR FOR
        SELECT 'inside_sales', 'Inside Sales'
        UNION ALL SELECT 'enterprise_sales', 'Enterprise Sales'
        UNION ALL SELECT 'onboarding', 'Customer Success (Onboarding)'
        UNION ALL SELECT 'account_management', 'Account Management'
        UNION ALL SELECT 'marketing_nurture', 'Marketing Nurture'
        UNION ALL SELECT 'service', 'Service'
        UNION ALL SELECT 'renewals', 'Renewals'
        UNION ALL SELECT 'win_back', 'Win-back'
        UNION ALL SELECT 'reactivation', 'Reactivation'
        UNION ALL SELECT 'rejects', NULL
        UNION ALL SELECT 'warnings', NULL;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET finished = TRUE;

    -- Use the directory set by the server. Each run gets a unique timestamp.
    IF COALESCE(@@secure_file_priv,'') = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No restricted export directory. Use 05_workbench_grids.sql.';
    END IF;
    SET prefix_path = CONCAT(REPLACE(@@secure_file_priv, CHAR(92), '/'),
                             'crm_', DATE_FORMAT(NOW(6),'%Y%m%d_%H%i%s_%f'), '_');

    OPEN files;
    write_files: LOOP
        FETCH files INTO file_name, team_name;
        IF finished THEN LEAVE write_files; END IF;

        -- Choose the columns for one file. Always include its header.
        IF team_name IS NULL THEN
            SET @query_text = CONCAT(
                'SELECT source_file,record_number,record_id,reason ',
                'FROM audit_export WHERE pos = 0 OR kind = ', QUOTE(file_name));
        ELSE
            SET @query_text = CONCAT(
                'SELECT priority,lead_id,full_name,stage,reason,team,score,company,email,phone ',
                'FROM queue_export WHERE pos = 0 OR team = ', QUOTE(team_name));
        END IF;

        -- MySQL requires an actual file name in INTO OUTFILE.
        SET @query_text = CONCAT(@query_text, ' ORDER BY pos INTO OUTFILE ',
            QUOTE(CONCAT(prefix_path, file_name, '.csv')),
            ' CHARACTER SET utf8mb4 FIELDS TERMINATED BY '','' ENCLOSED BY ''"'' ESCAPED BY ''"'' LINES TERMINATED BY ''\\n''');
        PREPARE csv_export FROM @query_text;
        EXECUTE csv_export;
        DEALLOCATE PREPARE csv_export;
    END LOOP;
    CLOSE files;
    SELECT prefix_path AS csv_file_prefix, 11 AS files_written;
END$$
DELIMITER ;
CALL export_crm();
