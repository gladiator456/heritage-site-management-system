/* =====================================================================
   HERITAGE SITE MANAGEMENT SYSTEM FOR INDIA  -  Group 19  (DBMS)
   Final implementation script (MySQL 8.0+, run in MySQL Workbench)

   Structure of this script
     PART 1  Schema         : the 23 tables of the submitted report, in the
                              same table names, column names, keys and FKs
     PART 2  Support objects: ErrorLog table + v_ticket_status view
                              (see the Deviation Justification page)
     PART 3  Reference data : lookup / master data
     PART 4  Prototype functions (stored procedures)
                1. BookTicket
                2. ProcessPayment
                3. CancelTicket
                4. RegisterHeritageSite
                5. CreateConservationProject
              + 3 read-only helpers: SearchHeritageSite,
                GetVisitorTicketHistory, GetSiteSnapshot
     PART 5  Demo            : success run + deliberate failure run for each
                               function, followed by integrity checks

   The whole script can be re-run top to bottom at any time: it drops and
   rebuilds the database, so every demo starts from the same clean state.
   ===================================================================== */

DROP DATABASE IF EXISTS heritage_site_management;
CREATE DATABASE heritage_site_management
    CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE heritage_site_management;

/* =====================================================================
   PART 1  -  SCHEMA (23 tables, exactly as in the submitted report)
   ===================================================================== */

-- ---------- A. Location ----------
CREATE TABLE State (
    state_id    INT AUTO_INCREMENT PRIMARY KEY,
    state_name  VARCHAR(100) NOT NULL UNIQUE,
    state_code  VARCHAR(10)  NOT NULL UNIQUE
) ENGINE=InnoDB;

CREATE TABLE District (
    district_id   INT AUTO_INCREMENT PRIMARY KEY,
    district_name VARCHAR(100) NOT NULL,
    state_id      INT NOT NULL,
    CONSTRAINT uq_district_name_state UNIQUE (district_name, state_id),
    CONSTRAINT fk_district_state FOREIGN KEY (state_id) REFERENCES State(state_id)
) ENGINE=InnoDB;

CREATE TABLE City (
    city_id      INT AUTO_INCREMENT PRIMARY KEY,
    city_name    VARCHAR(100) NOT NULL,
    pincode      VARCHAR(10),
    district_id  INT NOT NULL,
    CONSTRAINT fk_city_district FOREIGN KEY (district_id) REFERENCES District(district_id),
    -- supports the composite FK from HeritageSite (a site's city must lie in its district)
    CONSTRAINT uq_city_district_pair UNIQUE (city_id, district_id)
) ENGINE=InnoDB;

-- ---------- B. Heritage site core ----------
CREATE TABLE SiteType (
    type_id     INT AUTO_INCREMENT PRIMARY KEY,
    type_name   VARCHAR(100) NOT NULL UNIQUE,
    description VARCHAR(255)
) ENGINE=InnoDB;

CREATE TABLE Era (
    era_id      INT AUTO_INCREMENT PRIMARY KEY,
    era_name    VARCHAR(100) NOT NULL,
    dynasty     VARCHAR(100),
    start_year  INT,
    end_year    INT,
    CONSTRAINT chk_era_years CHECK (start_year IS NULL OR end_year IS NULL OR start_year <= end_year)
) ENGINE=InnoDB;

CREATE TABLE ProtectionStatus (
    status_id       INT AUTO_INCREMENT PRIMARY KEY,
    status_name     VARCHAR(20) NOT NULL UNIQUE,
    authority_level VARCHAR(50),
    CONSTRAINT chk_protection_name CHECK (status_name IN ('ASI','State','UNESCO','Unprotected'))
) ENGINE=InnoDB;

CREATE TABLE ManagingAgency (
    agency_id    INT AUTO_INCREMENT PRIMARY KEY,
    agency_name  VARCHAR(150) NOT NULL UNIQUE,
    agency_type  VARCHAR(10)  NOT NULL,
    email        VARCHAR(150),
    phone        VARCHAR(20),
    CONSTRAINT chk_agency_type CHECK (agency_type IN ('central','state','trust'))
) ENGINE=InnoDB;

CREATE TABLE HeritageSite (
    site_id        INT AUTO_INCREMENT PRIMARY KEY,
    site_name      VARCHAR(200) NOT NULL,
    description    TEXT,
    year_built     INT,
    area_hectares  DECIMAL(10,2),
    latitude       DECIMAL(9,6),
    longitude      DECIMAL(9,6),
    address        VARCHAR(255),
    district_id    INT NOT NULL,
    city_id        INT NULL,
    type_id        INT NOT NULL,
    era_id         INT NOT NULL,
    agency_id      INT NOT NULL,
    CONSTRAINT fk_site_district FOREIGN KEY (district_id) REFERENCES District(district_id),
    -- city_id -> City (nullable). Composite form also guarantees city belongs to the district.
    -- With city_id NULL the check is skipped (MATCH SIMPLE), so the city stays optional.
    CONSTRAINT fk_site_city_district FOREIGN KEY (city_id, district_id)
        REFERENCES City(city_id, district_id),
    CONSTRAINT fk_site_type   FOREIGN KEY (type_id)   REFERENCES SiteType(type_id),
    CONSTRAINT fk_site_era    FOREIGN KEY (era_id)    REFERENCES Era(era_id),
    CONSTRAINT fk_site_agency FOREIGN KEY (agency_id) REFERENCES ManagingAgency(agency_id),
    CONSTRAINT chk_site_area CHECK (area_hectares IS NULL OR area_hectares > 0),
    CONSTRAINT chk_site_lat  CHECK (latitude  IS NULL OR latitude  BETWEEN -90  AND 90),
    CONSTRAINT chk_site_long CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180)
) ENGINE=InnoDB;

CREATE TABLE SiteProtection (                       -- associative: HeritageSite M:N ProtectionStatus
    site_id           INT NOT NULL,
    status_id         INT NOT NULL,
    declaration_date  DATE,
    notification_no   VARCHAR(100),
    PRIMARY KEY (site_id, status_id),
    CONSTRAINT fk_sp_site   FOREIGN KEY (site_id)   REFERENCES HeritageSite(site_id) ON DELETE CASCADE,
    CONSTRAINT fk_sp_status FOREIGN KEY (status_id) REFERENCES ProtectionStatus(status_id)
) ENGINE=InnoDB;

CREATE TABLE VisitingHours (                        -- weak entity of HeritageSite
    site_id      INT NOT NULL,
    day_of_week  CHAR(3) NOT NULL,
    open_time    TIME,
    close_time   TIME,
    is_closed    BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY (site_id, day_of_week),
    CONSTRAINT fk_vh_site FOREIGN KEY (site_id) REFERENCES HeritageSite(site_id) ON DELETE CASCADE,
    CONSTRAINT chk_vh_day CHECK (day_of_week IN ('Mon','Tue','Wed','Thu','Fri','Sat','Sun')),
    CONSTRAINT chk_vh_times CHECK (
        (is_closed = TRUE) OR (open_time IS NOT NULL AND close_time IS NOT NULL AND open_time < close_time))
) ENGINE=InnoDB;

-- ---------- C. Staff ----------
CREATE TABLE Staff (
    staff_id    INT AUTO_INCREMENT PRIMARY KEY,
    first_name  VARCHAR(100) NOT NULL,
    last_name   VARCHAR(100) NOT NULL,
    role        VARCHAR(20)  NOT NULL,
    phone       VARCHAR(20),
    email       VARCHAR(150),
    hire_date   DATE,
    salary      DECIMAL(10,2),
    agency_id   INT NOT NULL,
    CONSTRAINT fk_staff_agency FOREIGN KEY (agency_id) REFERENCES ManagingAgency(agency_id),
    CONSTRAINT chk_staff_role CHECK (role IN ('Guide','Conservator','Security','Admin','Ticketing')),
    CONSTRAINT chk_staff_salary CHECK (salary IS NULL OR salary >= 0)
) ENGINE=InnoDB;

CREATE TABLE StaffAssignment (                      -- associative: Staff M:N HeritageSite over time
    assignment_id INT AUTO_INCREMENT PRIMARY KEY,
    staff_id      INT NOT NULL,
    site_id       INT NOT NULL,
    start_date    DATE NOT NULL,
    end_date      DATE NULL,
    shift         VARCHAR(20),
    CONSTRAINT fk_sa_staff FOREIGN KEY (staff_id) REFERENCES Staff(staff_id),
    CONSTRAINT fk_sa_site  FOREIGN KEY (site_id)  REFERENCES HeritageSite(site_id),
    CONSTRAINT chk_sa_dates CHECK (end_date IS NULL OR end_date >= start_date)
) ENGINE=InnoDB;

CREATE TABLE SiteInspection (
    inspection_id    INT AUTO_INCREMENT PRIMARY KEY,
    site_id          INT NOT NULL,
    inspector_id     INT NOT NULL,
    inspection_date  DATE NOT NULL,
    condition_rating VARCHAR(10) NOT NULL,
    remarks          VARCHAR(500),
    CONSTRAINT fk_si_site      FOREIGN KEY (site_id)      REFERENCES HeritageSite(site_id),
    CONSTRAINT fk_si_inspector FOREIGN KEY (inspector_id) REFERENCES Staff(staff_id),
    CONSTRAINT chk_si_rating CHECK (condition_rating IN ('Good','Fair','Poor','Critical'))
) ENGINE=InnoDB;

-- ---------- D. Visitors and ticketing ----------
CREATE TABLE Visitor (
    visitor_id   INT AUTO_INCREMENT PRIMARY KEY,
    first_name   VARCHAR(100) NOT NULL,
    last_name    VARCHAR(100) NOT NULL,
    email        VARCHAR(150),
    phone        VARCHAR(20),
    nationality  VARCHAR(60),
    id_type      VARCHAR(30),
    id_number    VARCHAR(50)
) ENGINE=InnoDB;

CREATE TABLE TicketCategory (
    category_id    INT AUTO_INCREMENT PRIMARY KEY,
    category_name  VARCHAR(100) NOT NULL UNIQUE,
    description    VARCHAR(255)
) ENGINE=InnoDB;

CREATE TABLE TicketPricing (                        -- associative: HeritageSite M:N TicketCategory, time dependent
    site_id         INT NOT NULL,
    category_id     INT NOT NULL,
    effective_from  DATE NOT NULL,
    fee             DECIMAL(10,2) NOT NULL,
    PRIMARY KEY (site_id, category_id, effective_from),
    CONSTRAINT fk_tp_site     FOREIGN KEY (site_id)     REFERENCES HeritageSite(site_id),
    CONSTRAINT fk_tp_category FOREIGN KEY (category_id) REFERENCES TicketCategory(category_id),
    CONSTRAINT chk_tp_fee CHECK (fee >= 0)
) ENGINE=InnoDB;

CREATE TABLE Ticket (
    ticket_id         INT AUTO_INCREMENT PRIMARY KEY,
    visitor_id        INT NOT NULL,
    site_id           INT NOT NULL,
    category_id       INT NOT NULL,
    visit_date        DATE NOT NULL,
    booking_datetime  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    price_paid        DECIMAL(10,2) NOT NULL,
    CONSTRAINT fk_ticket_visitor  FOREIGN KEY (visitor_id)  REFERENCES Visitor(visitor_id),
    CONSTRAINT fk_ticket_site     FOREIGN KEY (site_id)     REFERENCES HeritageSite(site_id),
    CONSTRAINT fk_ticket_category FOREIGN KEY (category_id) REFERENCES TicketCategory(category_id),
    CONSTRAINT chk_ticket_price CHECK (price_paid >= 0)
) ENGINE=InnoDB;

CREATE TABLE Payment (                              -- 1:N with Ticket: retries, partial payments, refunds
    payment_id      INT AUTO_INCREMENT PRIMARY KEY,
    ticket_id       INT NOT NULL,
    amount          DECIMAL(10,2) NOT NULL,
    payment_mode    VARCHAR(10)   NOT NULL,
    transaction_ref VARCHAR(100)  NULL,
    payment_status  VARCHAR(10)   NOT NULL,
    payment_date    DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_payment_ticket FOREIGN KEY (ticket_id) REFERENCES Ticket(ticket_id),
    -- UNIQUE ignores NULLs in MySQL: unique when present, NULL allowed (e.g. cash)
    CONSTRAINT uq_payment_txn UNIQUE (transaction_ref),
    CONSTRAINT chk_payment_amount CHECK (amount > 0),
    CONSTRAINT chk_payment_mode   CHECK (payment_mode IN ('UPI','Card','Cash')),
    CONSTRAINT chk_payment_status CHECK (payment_status IN ('Pending','Paid','Failed','Refunded'))
) ENGINE=InnoDB;

-- ---------- E. Conservation and funding ----------
CREATE TABLE Contractor (
    contractor_id    INT AUTO_INCREMENT PRIMARY KEY,
    contractor_name  VARCHAR(150) NOT NULL,
    registration_no  VARCHAR(50)  NOT NULL UNIQUE,
    contact_person   VARCHAR(100),
    phone            VARCHAR(20),
    email            VARCHAR(150)
) ENGINE=InnoDB;

CREATE TABLE ConservationProject (
    project_id         INT AUTO_INCREMENT PRIMARY KEY,
    site_id            INT NOT NULL,
    contractor_id      INT NOT NULL,
    agency_id          INT NOT NULL,
    title              VARCHAR(200) NOT NULL,
    description        TEXT,
    start_date         DATE NOT NULL,
    expected_end_date  DATE NOT NULL,
    actual_end_date    DATE NULL,
    status             VARCHAR(10) NOT NULL DEFAULT 'Planned',
    estimated_cost     DECIMAL(14,2) NOT NULL,
    CONSTRAINT fk_cp_site       FOREIGN KEY (site_id)       REFERENCES HeritageSite(site_id),
    CONSTRAINT fk_cp_contractor FOREIGN KEY (contractor_id) REFERENCES Contractor(contractor_id),
    CONSTRAINT fk_cp_agency     FOREIGN KEY (agency_id)     REFERENCES ManagingAgency(agency_id),
    CONSTRAINT chk_cp_status CHECK (status IN ('Planned','Ongoing','Completed')),
    CONSTRAINT chk_cp_cost   CHECK (estimated_cost >= 0),
    CONSTRAINT chk_cp_dates  CHECK (expected_end_date >= start_date
                                    AND (actual_end_date IS NULL OR actual_end_date >= start_date))
) ENGINE=InnoDB;

CREATE TABLE FundingSource (
    source_id    INT AUTO_INCREMENT PRIMARY KEY,
    source_name  VARCHAR(150) NOT NULL UNIQUE,
    source_type  VARCHAR(10)  NOT NULL,
    CONSTRAINT chk_fs_type CHECK (source_type IN ('Central','State','UNESCO','CSR','Donation'))
) ENGINE=InnoDB;

CREATE TABLE ProjectFunding (                       -- associative: ConservationProject M:N FundingSource
    project_id        INT NOT NULL,
    source_id         INT NOT NULL,
    amount_allocated  DECIMAL(14,2) NOT NULL,
    sanction_date     DATE,
    PRIMARY KEY (project_id, source_id),
    CONSTRAINT fk_pf_project FOREIGN KEY (project_id) REFERENCES ConservationProject(project_id),
    CONSTRAINT fk_pf_source  FOREIGN KEY (source_id)  REFERENCES FundingSource(source_id),
    CONSTRAINT chk_pf_amount CHECK (amount_allocated > 0)
) ENGINE=InnoDB;

-- ---------- F. Events ----------
CREATE TABLE Event (
    event_id             INT AUTO_INCREMENT PRIMARY KEY,
    site_id              INT NOT NULL,
    event_name           VARCHAR(200) NOT NULL,
    event_type           VARCHAR(12)  NOT NULL,
    description          TEXT,
    start_date           DATE NOT NULL,
    end_date             DATE NOT NULL,
    organizer_agency_id  INT NULL,
    CONSTRAINT fk_event_site   FOREIGN KEY (site_id) REFERENCES HeritageSite(site_id),
    CONSTRAINT fk_event_agency FOREIGN KEY (organizer_agency_id) REFERENCES ManagingAgency(agency_id),
    CONSTRAINT chk_event_type  CHECK (event_type IN ('Festival','Exhibition','Cultural')),
    CONSTRAINT chk_event_dates CHECK (end_date >= start_date)
) ENGINE=InnoDB;

/* =====================================================================
   PART 2  -  SUPPORT OBJECTS (not part of the 23 domain tables)
   ===================================================================== */

-- Error/audit log written by the prototype functions when a transaction fails.
CREATE TABLE ErrorLog (
    log_id          INT AUTO_INCREMENT PRIMARY KEY,
    logged_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    procedure_name  VARCHAR(64)  NOT NULL,
    sql_state       CHAR(5),
    error_no        INT,
    error_message   VARCHAR(500),
    input_summary   VARCHAR(500)
) ENGINE=InnoDB;

-- Derived ticket state (the Ticket table has no status column in the report).
CREATE VIEW v_ticket_status AS
SELECT  t.ticket_id,
        t.visitor_id,
        t.site_id,
        t.visit_date,
        t.price_paid                                                   AS ticket_price,
        COALESCE(SUM(CASE p.payment_status WHEN 'Paid'     THEN  p.amount
                                           WHEN 'Refunded' THEN -p.amount
                                           ELSE 0 END), 0)             AS net_paid,
        CASE
            WHEN SUM(p.payment_status = 'Refunded') > 0                THEN 'Cancelled'
            WHEN COALESCE(SUM(CASE p.payment_status WHEN 'Paid' THEN p.amount ELSE 0 END),0)
                 >= t.price_paid                                       THEN 'Paid'
            WHEN COALESCE(SUM(CASE p.payment_status WHEN 'Paid' THEN p.amount ELSE 0 END),0) > 0
                                                                       THEN 'Partially Paid'
            ELSE 'Unpaid'
        END                                                            AS ticket_state
FROM Ticket t
LEFT JOIN Payment p ON p.ticket_id = t.ticket_id
GROUP BY t.ticket_id, t.visitor_id, t.site_id, t.visit_date, t.price_paid;

/* =====================================================================
   PART 3  -  REFERENCE (MASTER) DATA
   ===================================================================== */
INSERT INTO State (state_name, state_code) VALUES
 ('Delhi','DL'), ('Uttar Pradesh','UP'), ('Rajasthan','RJ'), ('Maharashtra','MH');

INSERT INTO District (district_name, state_id) VALUES
 ('Central Delhi',1), ('Agra',2), ('Jaipur',3), ('Aurangabad',4);

INSERT INTO City (city_name, pincode, district_id) VALUES
 ('Delhi','110006',1), ('Agra','282001',2), ('Jaipur','302001',3);
-- Aurangabad district deliberately has no city row: Ajanta is registered without a city (optional FK).

INSERT INTO SiteType (type_name, description) VALUES
 ('Fort','Fortified military or royal complex'),
 ('Palace','Royal residence'),
 ('Temple','Place of Hindu/Jain/Buddhist worship'),
 ('Monument','Memorial, tomb or commemorative structure'),
 ('Cave','Rock-cut cave complex'),
 ('Archaeological Site','Excavated settlement or ruins');

INSERT INTO Era (era_name, dynasty, start_year, end_year) VALUES
 ('Ancient','Satavahana / Vakataka', -200, 650),
 ('Medieval','Rajput', 700, 1526),
 ('Mughal','Mughal', 1526, 1857),
 ('Colonial','British', 1858, 1947);

INSERT INTO ProtectionStatus (status_name, authority_level) VALUES
 ('ASI','Central'), ('State','State'), ('UNESCO','International'), ('Unprotected','None');

INSERT INTO ManagingAgency (agency_name, agency_type, email, phone) VALUES
 ('ASI Delhi Circle','central','delhi.circle@asi.example','011-20000001'),
 ('ASI Agra Circle','central','agra.circle@asi.example','0562-20000002'),
 ('Rajasthan Dept. of Archaeology and Museums','state','info@rajarch.example','0141-20000003'),
 ('ASI Aurangabad Circle','central','aurangabad.circle@asi.example','0240-20000004');

INSERT INTO TicketCategory (category_name, description) VALUES
 ('Indian Adult','Indian citizen aged 12 and above'),
 ('Foreign Adult','Foreign national aged 12 and above'),
 ('Student','Student with valid ID'),
 ('Child','Child under 12');

INSERT INTO Contractor (contractor_name, registration_no, contact_person, phone, email) VALUES
 ('Heritage Restoration Pvt Ltd','REG-HR-2019-01','R. Menon','9800000001','hr@restore.example'),
 ('Stonecraft Conservators','REG-SC-2021-07','A. Khan','9800000002','sc@stonecraft.example');

INSERT INTO FundingSource (source_name, source_type) VALUES
 ('Ministry of Culture','Central'),
 ('State Tourism Fund','State'),
 ('UNESCO Heritage Fund','UNESCO'),
 ('Tata CSR Heritage Programme','CSR'),
 ('Individual Donations','Donation');

INSERT INTO Visitor (first_name,last_name,email,phone,nationality,id_type,id_number) VALUES
 ('Aarav','Sharma','aarav@mail.example','9811111111','Indian','Aadhaar','XXXX-0001'),
 ('Meera','Iyer','meera@mail.example','9822222222','Indian','Aadhaar','XXXX-0002'),
 ('John','Smith','john@mail.example','+44700000003','British','Passport','P-GB-0003'),
 ('Sara','Khan','sara@mail.example','9844444444','Indian','Aadhaar','XXXX-0004');

INSERT INTO Staff (first_name,last_name,role,phone,email,hire_date,salary,agency_id) VALUES
 ('Ramesh','Kumar','Guide','9700000001','ramesh@asi.example','2018-04-01',32000,1),
 ('Sunita','Rao','Conservator','9700000002','sunita@asi.example','2015-07-15',62000,1),
 ('Vikram','Singh','Security','9700000003','vikram@asi.example','2020-01-10',28000,2),
 ('Anita','Das','Ticketing','9700000004','anita@asi.example','2021-09-05',30000,2),
 ('Pooja','Shekhawat','Conservator','9700000005','pooja@raj.example','2017-03-20',58000,3);

/* =====================================================================
   PART 4  -  PROTOTYPE FUNCTIONS (stored procedures)

   Common conventions
   * Every write procedure runs as ONE transaction (START TRANSACTION ... COMMIT).
   * Any error (constraint violation, FK failure, or a business-rule
     SIGNAL) fires the EXIT HANDLER, which
        1. captures the error with GET DIAGNOSTICS,
        2. ROLLBACKs so no partial data remains,
        3. writes a row to ErrorLog (after the rollback so the log survives),
        4. returns p_status = 'ERROR' and a readable p_message.
     On success p_status = 'SUCCESS'.
   * All procedures are re-runnable: no temp state is kept between calls.
   ===================================================================== */
DELIMITER $$

/* ---------------------------------------------------------------------
   1. BookTicket
   Books a ticket; the price is looked up from TicketPricing (latest
   effective_from on or before the booking date). Checks that visitor,
   site and category exist, the visit date is not in the past, and the
   site is open on that weekday.
   --------------------------------------------------------------------- */
CREATE PROCEDURE BookTicket(
    IN  p_visitor_id  INT,
    IN  p_site_id     INT,
    IN  p_category_id INT,
    IN  p_visit_date  DATE,
    OUT p_ticket_id   INT,
    OUT p_price       DECIMAL(10,2),
    OUT p_status      VARCHAR(10),
    OUT p_message     VARCHAR(255)
)
BEGIN
    DECLARE v_sqlstate CHAR(5)       DEFAULT '00000';
    DECLARE v_errno    INT           DEFAULT 0;
    DECLARE v_msg      VARCHAR(500)  DEFAULT '';
    DECLARE v_count    INT           DEFAULT 0;
    DECLARE v_closed   BOOLEAN       DEFAULT NULL;
    DECLARE v_fee      DECIMAL(10,2) DEFAULT NULL;
    DECLARE v_day      CHAR(3);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            v_sqlstate = RETURNED_SQLSTATE, v_errno = MYSQL_ERRNO, v_msg = MESSAGE_TEXT;
        ROLLBACK;
        INSERT INTO ErrorLog (procedure_name, sql_state, error_no, error_message, input_summary)
        VALUES ('BookTicket', v_sqlstate, v_errno, v_msg,
                CONCAT('visitor=', IFNULL(p_visitor_id,'NULL'), ', site=', IFNULL(p_site_id,'NULL'),
                       ', category=', IFNULL(p_category_id,'NULL'), ', visit_date=', IFNULL(p_visit_date,'NULL')));
        COMMIT;
        SET p_ticket_id = NULL;
        SET p_price     = NULL;
        SET p_status    = 'ERROR';
        SET p_message   = LEFT(v_msg, 255);
    END;

    SET p_ticket_id = NULL;
    SET p_price     = NULL;

    START TRANSACTION;

    IF p_visit_date IS NULL OR p_visit_date < CURDATE() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Visit date must be today or a future date';
    END IF;

    SELECT COUNT(*) INTO v_count FROM Visitor WHERE visitor_id = p_visitor_id;
    IF v_count = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Visitor does not exist';
    END IF;

    SELECT COUNT(*) INTO v_count FROM HeritageSite WHERE site_id = p_site_id;
    IF v_count = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Heritage site does not exist';
    END IF;

    SELECT COUNT(*) INTO v_count FROM TicketCategory WHERE category_id = p_category_id;
    IF v_count = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket category does not exist';
    END IF;

    -- weekday name independent of the server locale
    SET v_day = ELT(WEEKDAY(p_visit_date) + 1, 'Mon','Tue','Wed','Thu','Fri','Sat','Sun');
    SELECT is_closed INTO v_closed
      FROM VisitingHours WHERE site_id = p_site_id AND day_of_week = v_day;
    IF v_closed IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No visiting hours defined for the site on that weekday';
    END IF;
    IF v_closed = TRUE THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Site is closed (weekly off) on the requested visit date';
    END IF;

    -- price valid on the booking date
    SELECT fee INTO v_fee
      FROM TicketPricing
     WHERE site_id = p_site_id AND category_id = p_category_id AND effective_from <= CURDATE()
     ORDER BY effective_from DESC LIMIT 1;
    IF v_fee IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No ticket price is defined for this site and category';
    END IF;

    INSERT INTO Ticket (visitor_id, site_id, category_id, visit_date, booking_datetime, price_paid)
    VALUES (p_visitor_id, p_site_id, p_category_id, p_visit_date, NOW(), v_fee);

    SET p_ticket_id = LAST_INSERT_ID();
    SET p_price     = v_fee;

    COMMIT;
    SET p_status  = 'SUCCESS';
    SET p_message = CONCAT('Ticket ', p_ticket_id, ' booked, price ', v_fee);
END$$

/* ---------------------------------------------------------------------
   2. ProcessPayment
   Records one payment attempt for a ticket. The ticket row is locked
   (FOR UPDATE) so two simultaneous payments cannot overpay it.
   p_gateway_result = 'Paid'   -> counts toward the ticket price (partial
                                  payments allowed, never above the price)
                      'Failed' -> attempt kept as history, no money counted
   Retries therefore create new Payment rows (1:N Ticket-Payment).
   --------------------------------------------------------------------- */
CREATE PROCEDURE ProcessPayment(
    IN  p_ticket_id       INT,
    IN  p_amount          DECIMAL(10,2),
    IN  p_payment_mode    VARCHAR(10),
    IN  p_transaction_ref VARCHAR(100),
    IN  p_gateway_result  VARCHAR(10),
    OUT p_payment_id      INT,
    OUT p_status          VARCHAR(10),
    OUT p_message         VARCHAR(255)
)
BEGIN
    DECLARE v_sqlstate CHAR(5)       DEFAULT '00000';
    DECLARE v_errno    INT           DEFAULT 0;
    DECLARE v_msg      VARCHAR(500)  DEFAULT '';
    DECLARE v_price    DECIMAL(10,2) DEFAULT NULL;
    DECLARE v_visit    DATE          DEFAULT NULL;
    DECLARE v_paid     DECIMAL(10,2) DEFAULT 0;
    DECLARE v_refunds  INT           DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            v_sqlstate = RETURNED_SQLSTATE, v_errno = MYSQL_ERRNO, v_msg = MESSAGE_TEXT;
        ROLLBACK;
        INSERT INTO ErrorLog (procedure_name, sql_state, error_no, error_message, input_summary)
        VALUES ('ProcessPayment', v_sqlstate, v_errno, v_msg,
                CONCAT('ticket=', IFNULL(p_ticket_id,'NULL'), ', amount=', IFNULL(p_amount,'NULL'),
                       ', mode=', IFNULL(p_payment_mode,'NULL'), ', txn=', IFNULL(p_transaction_ref,'NULL'),
                       ', result=', IFNULL(p_gateway_result,'NULL')));
        COMMIT;
        SET p_payment_id = NULL;
        SET p_status     = 'ERROR';
        SET p_message    = LEFT(v_msg, 255);
    END;

    SET p_payment_id = NULL;

    START TRANSACTION;

    IF p_gateway_result IS NULL OR p_gateway_result NOT IN ('Paid','Failed') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Gateway result must be Paid or Failed';
    END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment amount must be greater than zero';
    END IF;

    -- lock the ticket row: serialises concurrent payments for the same ticket
    SELECT price_paid, visit_date INTO v_price, v_visit
      FROM Ticket WHERE ticket_id = p_ticket_id FOR UPDATE;
    IF v_price IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket does not exist';
    END IF;
    IF v_visit < CURDATE() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Visit date has passed; payment no longer accepted';
    END IF;

    SELECT COUNT(*) INTO v_refunds FROM Payment
     WHERE ticket_id = p_ticket_id AND payment_status = 'Refunded';
    IF v_refunds > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket has been cancelled and refunded; payment not accepted';
    END IF;

    IF p_gateway_result = 'Paid' THEN
        SELECT COALESCE(SUM(amount),0) INTO v_paid FROM Payment
         WHERE ticket_id = p_ticket_id AND payment_status = 'Paid';
        IF v_paid + p_amount > v_price THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Amount exceeds the outstanding balance of the ticket';
        END IF;
    END IF;

    INSERT INTO Payment (ticket_id, amount, payment_mode, transaction_ref, payment_status, payment_date)
    VALUES (p_ticket_id, p_amount, p_payment_mode, p_transaction_ref, p_gateway_result, NOW());

    SET p_payment_id = LAST_INSERT_ID();
    COMMIT;

    SET p_status = 'SUCCESS';
    IF p_gateway_result = 'Failed' THEN
        SET p_message = 'Failed attempt recorded; ticket still awaiting payment';
    ELSEIF v_paid + p_amount = v_price THEN
        SET p_message = 'Payment recorded; ticket fully paid';
    ELSE
        SET p_message = CONCAT('Partial payment recorded; balance ', v_price - v_paid - p_amount);
    END IF;
END$$

/* ---------------------------------------------------------------------
   3. CancelTicket
   Cancels a paid ticket before its visit date and records a full refund
   of the net amount paid as a 'Refunded' Payment row (history preserved).
   A ticket with no payment history at all is simply removed.
   --------------------------------------------------------------------- */
CREATE PROCEDURE CancelTicket(
    IN  p_ticket_id  INT,
    OUT p_refund     DECIMAL(10,2),
    OUT p_status     VARCHAR(10),
    OUT p_message    VARCHAR(255)
)
BEGIN
    DECLARE v_sqlstate CHAR(5)       DEFAULT '00000';
    DECLARE v_errno    INT           DEFAULT 0;
    DECLARE v_msg      VARCHAR(500)  DEFAULT '';
    DECLARE v_price    DECIMAL(10,2) DEFAULT NULL;
    DECLARE v_visit    DATE          DEFAULT NULL;
    DECLARE v_net      DECIMAL(10,2) DEFAULT 0;
    DECLARE v_rows     INT           DEFAULT 0;
    DECLARE v_refunds  INT           DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            v_sqlstate = RETURNED_SQLSTATE, v_errno = MYSQL_ERRNO, v_msg = MESSAGE_TEXT;
        ROLLBACK;
        INSERT INTO ErrorLog (procedure_name, sql_state, error_no, error_message, input_summary)
        VALUES ('CancelTicket', v_sqlstate, v_errno, v_msg, CONCAT('ticket=', IFNULL(p_ticket_id,'NULL')));
        COMMIT;
        SET p_refund  = NULL;
        SET p_status  = 'ERROR';
        SET p_message = LEFT(v_msg, 255);
    END;

    SET p_refund = NULL;

    START TRANSACTION;

    SELECT price_paid, visit_date INTO v_price, v_visit
      FROM Ticket WHERE ticket_id = p_ticket_id FOR UPDATE;
    IF v_price IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket does not exist';
    END IF;
    IF v_visit < CURDATE() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Visit date has passed; ticket cannot be cancelled';
    END IF;

    SELECT COUNT(*) INTO v_rows FROM Payment WHERE ticket_id = p_ticket_id;
    SELECT COUNT(*) INTO v_refunds FROM Payment WHERE ticket_id = p_ticket_id AND payment_status = 'Refunded';
    IF v_refunds > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket is already cancelled and refunded';
    END IF;

    SELECT COALESCE(SUM(amount),0) INTO v_net FROM Payment
     WHERE ticket_id = p_ticket_id AND payment_status = 'Paid';

    IF v_net > 0 THEN
        INSERT INTO Payment (ticket_id, amount, payment_mode, transaction_ref, payment_status, payment_date)
        SELECT p_ticket_id, v_net, payment_mode, CONCAT('REFUND-T', p_ticket_id, '-', UNIX_TIMESTAMP()),
               'Refunded', NOW()
          FROM Payment
         WHERE ticket_id = p_ticket_id AND payment_status = 'Paid'
         ORDER BY payment_date DESC, payment_id DESC LIMIT 1;
        SET p_refund  = v_net;
        SET p_message = CONCAT('Ticket ', p_ticket_id, ' cancelled; refund of ', v_net, ' recorded');
    ELSEIF v_rows = 0 THEN
        DELETE FROM Ticket WHERE ticket_id = p_ticket_id;
        SET p_refund  = 0;
        SET p_message = CONCAT('Unpaid ticket ', p_ticket_id, ' removed; nothing to refund');
    ELSE
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Ticket has only failed/pending payment attempts; nothing to refund';
    END IF;

    COMMIT;
    SET p_status = 'SUCCESS';
END$$

/* ---------------------------------------------------------------------
   4. RegisterHeritageSite
   Registers a new site with everything it needs in ONE transaction:
     HeritageSite row, 1..n SiteProtection rows, 7 VisitingHours rows
     (one weekly-off day optional) and optional TicketPricing rows.
   p_protections : JSON array, e.g.
        [{"status_id":1,"declaration_date":"1913-01-01","notification_no":"N-1"}]
   p_prices      : JSON array (or NULL), e.g.
        [{"category_id":1,"fee":50,"effective_from":"2026-01-01"}]
   --------------------------------------------------------------------- */
CREATE PROCEDURE RegisterHeritageSite(
    IN  p_site_name     VARCHAR(200),
    IN  p_description   TEXT,
    IN  p_year_built    INT,
    IN  p_area          DECIMAL(10,2),
    IN  p_latitude      DECIMAL(9,6),
    IN  p_longitude     DECIMAL(9,6),
    IN  p_address       VARCHAR(255),
    IN  p_district_id   INT,
    IN  p_city_id       INT,
    IN  p_type_id       INT,
    IN  p_era_id        INT,
    IN  p_agency_id     INT,
    IN  p_protections   JSON,
    IN  p_weekly_off    CHAR(3),
    IN  p_open_time     TIME,
    IN  p_close_time    TIME,
    IN  p_prices        JSON,
    OUT p_site_id       INT,
    OUT p_status        VARCHAR(10),
    OUT p_message       VARCHAR(255)
)
BEGIN
    DECLARE v_sqlstate CHAR(5)      DEFAULT '00000';
    DECLARE v_errno    INT          DEFAULT 0;
    DECLARE v_msg      VARCHAR(500) DEFAULT '';
    DECLARE v_prot_cnt INT          DEFAULT 0;
    DECLARE v_unprot   INT          DEFAULT 0;
    DECLARE v_i        INT          DEFAULT 0;
    DECLARE v_day      CHAR(3);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            v_sqlstate = RETURNED_SQLSTATE, v_errno = MYSQL_ERRNO, v_msg = MESSAGE_TEXT;
        ROLLBACK;
        INSERT INTO ErrorLog (procedure_name, sql_state, error_no, error_message, input_summary)
        VALUES ('RegisterHeritageSite', v_sqlstate, v_errno, v_msg,
                CONCAT('site=', IFNULL(p_site_name,'NULL'), ', district=', IFNULL(p_district_id,'NULL'),
                       ', city=', IFNULL(p_city_id,'NULL'), ', type=', IFNULL(p_type_id,'NULL'),
                       ', era=', IFNULL(p_era_id,'NULL'), ', agency=', IFNULL(p_agency_id,'NULL')));
        COMMIT;
        SET p_site_id = NULL;
        SET p_status  = 'ERROR';
        SET p_message = LEFT(v_msg, 255);
    END;

    SET p_site_id = NULL;

    START TRANSACTION;

    IF p_site_name IS NULL OR TRIM(p_site_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Site name is required';
    END IF;
    IF p_open_time IS NULL OR p_close_time IS NULL OR p_open_time >= p_close_time THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Opening time must be earlier than closing time';
    END IF;
    IF p_weekly_off IS NOT NULL AND p_weekly_off NOT IN ('Mon','Tue','Wed','Thu','Fri','Sat','Sun') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Weekly off must be Mon..Sun or NULL';
    END IF;
    IF p_protections IS NULL OR JSON_LENGTH(p_protections) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'At least one protection status is required';
    END IF;

    -- 'Unprotected' cannot be combined with any other protection status
    SELECT COUNT(*) INTO v_prot_cnt FROM JSON_TABLE(p_protections, '$[*]'
        COLUMNS (status_id INT PATH '$.status_id')) jt;
    SELECT COUNT(*) INTO v_unprot
      FROM JSON_TABLE(p_protections, '$[*]' COLUMNS (status_id INT PATH '$.status_id')) jt
      JOIN ProtectionStatus ps ON ps.status_id = jt.status_id
     WHERE ps.status_name = 'Unprotected';
    IF v_unprot > 0 AND v_prot_cnt > 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Unprotected cannot be combined with another protection status';
    END IF;

    -- 1) the site (FK / composite city-district check enforced here)
    INSERT INTO HeritageSite (site_name, description, year_built, area_hectares, latitude, longitude,
                              address, district_id, city_id, type_id, era_id, agency_id)
    VALUES (p_site_name, p_description, p_year_built, p_area, p_latitude, p_longitude,
            p_address, p_district_id, p_city_id, p_type_id, p_era_id, p_agency_id);
    SET p_site_id = LAST_INSERT_ID();

    -- 2) protection statuses
    INSERT INTO SiteProtection (site_id, status_id, declaration_date, notification_no)
    SELECT p_site_id, jt.status_id, jt.declaration_date, jt.notification_no
      FROM JSON_TABLE(p_protections, '$[*]' COLUMNS (
               status_id        INT          PATH '$.status_id',
               declaration_date DATE         PATH '$.declaration_date' NULL ON EMPTY,
               notification_no  VARCHAR(100) PATH '$.notification_no'  NULL ON EMPTY)) jt;

    -- 3) seven weekly visiting-hours rows
    WHILE v_i < 7 DO
        SET v_day = ELT(v_i + 1, 'Mon','Tue','Wed','Thu','Fri','Sat','Sun');
        IF p_weekly_off IS NOT NULL AND v_day = p_weekly_off THEN
            INSERT INTO VisitingHours (site_id, day_of_week, open_time, close_time, is_closed)
            VALUES (p_site_id, v_day, NULL, NULL, TRUE);
        ELSE
            INSERT INTO VisitingHours (site_id, day_of_week, open_time, close_time, is_closed)
            VALUES (p_site_id, v_day, p_open_time, p_close_time, FALSE);
        END IF;
        SET v_i = v_i + 1;
    END WHILE;

    -- 4) optional initial ticket prices
    IF p_prices IS NOT NULL AND JSON_LENGTH(p_prices) > 0 THEN
        INSERT INTO TicketPricing (site_id, category_id, effective_from, fee)
        SELECT p_site_id, jt.category_id, jt.effective_from, jt.fee
          FROM JSON_TABLE(p_prices, '$[*]' COLUMNS (
                   category_id    INT           PATH '$.category_id',
                   effective_from DATE          PATH '$.effective_from',
                   fee            DECIMAL(10,2) PATH '$.fee')) jt;
    END IF;

    COMMIT;
    SET p_status  = 'SUCCESS';
    SET p_message = CONCAT('Site ', p_site_id, ' registered with protection, visiting hours and pricing');
END$$

/* ---------------------------------------------------------------------
   5. CreateConservationProject
   Creates a project (status 'Planned') and allocates its funding from one
   or more sources in ONE transaction. Total allocation may not exceed the
   estimated cost; every source must be unique and valid.
   p_funding : JSON array, e.g.
        [{"source_id":1,"amount":500000,"sanction_date":"2026-02-01"}]
   --------------------------------------------------------------------- */
CREATE PROCEDURE CreateConservationProject(
    IN  p_site_id        INT,
    IN  p_contractor_id  INT,
    IN  p_agency_id      INT,
    IN  p_title          VARCHAR(200),
    IN  p_description    TEXT,
    IN  p_start_date     DATE,
    IN  p_expected_end   DATE,
    IN  p_estimated_cost DECIMAL(14,2),
    IN  p_funding        JSON,
    OUT p_project_id     INT,
    OUT p_status         VARCHAR(10),
    OUT p_message        VARCHAR(255)
)
BEGIN
    DECLARE v_sqlstate CHAR(5)       DEFAULT '00000';
    DECLARE v_errno    INT           DEFAULT 0;
    DECLARE v_msg      VARCHAR(500)  DEFAULT '';
    DECLARE v_total    DECIMAL(14,2) DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1
            v_sqlstate = RETURNED_SQLSTATE, v_errno = MYSQL_ERRNO, v_msg = MESSAGE_TEXT;
        ROLLBACK;
        INSERT INTO ErrorLog (procedure_name, sql_state, error_no, error_message, input_summary)
        VALUES ('CreateConservationProject', v_sqlstate, v_errno, v_msg,
                CONCAT('site=', IFNULL(p_site_id,'NULL'), ', contractor=', IFNULL(p_contractor_id,'NULL'),
                       ', agency=', IFNULL(p_agency_id,'NULL'), ', title=', IFNULL(p_title,'NULL'),
                       ', cost=', IFNULL(p_estimated_cost,'NULL')));
        COMMIT;
        SET p_project_id = NULL;
        SET p_status     = 'ERROR';
        SET p_message    = LEFT(v_msg, 255);
    END;

    SET p_project_id = NULL;

    START TRANSACTION;

    IF p_title IS NULL OR TRIM(p_title) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Project title is required';
    END IF;
    IF p_estimated_cost IS NULL OR p_estimated_cost <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Estimated cost must be greater than zero';
    END IF;
    IF p_start_date IS NULL OR p_expected_end IS NULL OR p_expected_end < p_start_date THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expected end date must not be before the start date';
    END IF;
    IF p_funding IS NULL OR JSON_LENGTH(p_funding) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'At least one funding source is required';
    END IF;

    SELECT COALESCE(SUM(jt.amount),0) INTO v_total
      FROM JSON_TABLE(p_funding, '$[*]' COLUMNS (amount DECIMAL(14,2) PATH '$.amount')) jt;
    IF v_total > p_estimated_cost THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Total funding allocated exceeds the estimated project cost';
    END IF;

    INSERT INTO ConservationProject (site_id, contractor_id, agency_id, title, description,
                                     start_date, expected_end_date, actual_end_date, status, estimated_cost)
    VALUES (p_site_id, p_contractor_id, p_agency_id, p_title, p_description,
            p_start_date, p_expected_end, NULL, 'Planned', p_estimated_cost);
    SET p_project_id = LAST_INSERT_ID();

    INSERT INTO ProjectFunding (project_id, source_id, amount_allocated, sanction_date)
    SELECT p_project_id, jt.source_id, jt.amount, jt.sanction_date
      FROM JSON_TABLE(p_funding, '$[*]' COLUMNS (
               source_id     INT           PATH '$.source_id',
               amount        DECIMAL(14,2) PATH '$.amount',
               sanction_date DATE          PATH '$.sanction_date' NULL ON EMPTY)) jt;

    COMMIT;
    SET p_status  = 'SUCCESS';
    SET p_message = CONCAT('Project ', p_project_id, ' created; funded ', v_total, ' of ', p_estimated_cost);
END$$

/* ---------------------------------------------------------------------
   Read-only helpers (supporting queries, not among the five functions)
   --------------------------------------------------------------------- */
CREATE PROCEDURE SearchHeritageSite(IN p_search VARCHAR(100))
BEGIN
    SELECT hs.site_id, hs.site_name, st.type_name, e.era_name,
           d.district_name, s.state_name, ma.agency_name
      FROM HeritageSite hs
      JOIN SiteType st ON st.type_id = hs.type_id
      JOIN Era e ON e.era_id = hs.era_id
      JOIN District d ON d.district_id = hs.district_id
      JOIN State s ON s.state_id = d.state_id
      JOIN ManagingAgency ma ON ma.agency_id = hs.agency_id
     WHERE hs.site_name LIKE CONCAT('%', p_search, '%')
     ORDER BY hs.site_name;
END$$

CREATE PROCEDURE GetVisitorTicketHistory(IN p_visitor_id INT)
BEGIN
    SELECT v.ticket_id, hs.site_name, tc.category_name, v.visit_date,
           v.ticket_price, v.net_paid, v.ticket_state
      FROM v_ticket_status v
      JOIN Ticket t ON t.ticket_id = v.ticket_id
      JOIN HeritageSite hs ON hs.site_id = v.site_id
      JOIN TicketCategory tc ON tc.category_id = t.category_id
     WHERE v.visitor_id = p_visitor_id
     ORDER BY t.booking_datetime DESC, v.ticket_id DESC;
END$$

CREATE PROCEDURE GetSiteSnapshot(IN p_site_id INT)
BEGIN
    -- 1) site profile
    SELECT hs.site_id, hs.site_name, st.type_name, e.era_name, ma.agency_name,
           d.district_name, c.city_name, s.state_name
      FROM HeritageSite hs
      JOIN SiteType st ON st.type_id = hs.type_id
      JOIN Era e ON e.era_id = hs.era_id
      JOIN ManagingAgency ma ON ma.agency_id = hs.agency_id
      JOIN District d ON d.district_id = hs.district_id
      JOIN State s ON s.state_id = d.state_id
      LEFT JOIN City c ON c.city_id = hs.city_id
     WHERE hs.site_id = p_site_id;
    -- 2) protection statuses
    SELECT ps.status_name, sp.declaration_date, sp.notification_no
      FROM SiteProtection sp JOIN ProtectionStatus ps ON ps.status_id = sp.status_id
     WHERE sp.site_id = p_site_id;
    -- 3) current ticket prices (latest effective_from on or before today)
    SELECT tc.category_name, tp.fee, tp.effective_from
      FROM TicketPricing tp
      JOIN TicketCategory tc ON tc.category_id = tp.category_id
     WHERE tp.site_id = p_site_id
       AND tp.effective_from = (SELECT MAX(x.effective_from) FROM TicketPricing x
                                 WHERE x.site_id = tp.site_id AND x.category_id = tp.category_id
                                   AND x.effective_from <= CURDATE());
    -- 4) ticketing summary by ticket state
    SELECT ticket_state, COUNT(*) AS tickets, SUM(net_paid) AS net_revenue
      FROM v_ticket_status WHERE site_id = p_site_id GROUP BY ticket_state;
    -- 5) conservation projects with funding coverage
    SELECT cp.project_id, cp.title, cp.status, cp.estimated_cost,
           COALESCE(SUM(pf.amount_allocated),0) AS funded,
           ROUND(100 * COALESCE(SUM(pf.amount_allocated),0) / cp.estimated_cost, 1) AS funded_pct
      FROM ConservationProject cp
      LEFT JOIN ProjectFunding pf ON pf.project_id = cp.project_id
     WHERE cp.site_id = p_site_id
     GROUP BY cp.project_id, cp.title, cp.status, cp.estimated_cost;
    -- 6) latest inspection and upcoming events
    SELECT si.inspection_date, si.condition_rating, si.remarks
      FROM SiteInspection si WHERE si.site_id = p_site_id
     ORDER BY si.inspection_date DESC LIMIT 1;
    SELECT event_name, event_type, start_date, end_date
      FROM Event WHERE site_id = p_site_id AND end_date >= CURDATE() ORDER BY start_date;
END$$

DELIMITER ;

/* =====================================================================
   PART 5  -  DEMO  (run section by section; each has an expected result)
   ===================================================================== */

-- Demo dates are computed from today's date, so the script is repeatable.
-- @wed = a Wednesday at least 7 days ahead; @mon = a Monday at least 7 days ahead.
SET @base = DATE_ADD(CURDATE(), INTERVAL 7 DAY);
SET @wed  = DATE_ADD(@base, INTERVAL MOD(2 - WEEKDAY(@base) + 7, 7) DAY);
SET @mon  = DATE_ADD(@base, INTERVAL MOD(0 - WEEKDAY(@base) + 7, 7) DAY);

/* ---- D0. Build the sample sites with function 4 (RegisterHeritageSite) ---- */
CALL RegisterHeritageSite('Red Fort','Mughal-era fort and UNESCO World Heritage Site',1648,49.0,28.656200,77.241000,
     'Netaji Subhash Marg, Lal Qila, Delhi',1,1,1,3,1,
     '[{"status_id":1,"declaration_date":"1913-01-01","notification_no":"ASI-DL-001"},
       {"status_id":3,"declaration_date":"2007-07-02","notification_no":"UNESCO-231"}]',
     'Mon','09:30:00','16:30:00',
     '[{"category_id":1,"fee":35,"effective_from":"2020-01-01"},
       {"category_id":1,"fee":50,"effective_from":"2026-01-01"},
       {"category_id":2,"fee":600,"effective_from":"2020-01-01"},
       {"category_id":3,"fee":20,"effective_from":"2020-01-01"},
       {"category_id":4,"fee":0,"effective_from":"2020-01-01"}]',
     @site1, @st, @msg);
CALL RegisterHeritageSite('Taj Mahal','Ivory-white marble mausoleum at Agra',1653,17.0,27.175100,78.042100,
     'Dharmapuri, Forest Colony, Agra',2,2,4,3,2,
     '[{"status_id":1,"declaration_date":"1920-01-01","notification_no":"ASI-UP-014"},
       {"status_id":3,"declaration_date":"1983-12-01","notification_no":"UNESCO-252"}]',
     'Fri','06:00:00','19:00:00',
     '[{"category_id":1,"fee":50,"effective_from":"2020-01-01"},
       {"category_id":2,"fee":1100,"effective_from":"2020-01-01"},
       {"category_id":3,"fee":25,"effective_from":"2020-01-01"}]',
     @site2, @st, @msg);
CALL RegisterHeritageSite('Amber Fort','Hill fort of the Kachwaha Rajputs',1592,4.0,26.985500,75.851300,
     'Devisinghpura, Amer, Jaipur',3,3,1,2,3,
     '[{"status_id":2,"declaration_date":"1950-01-01","notification_no":"RJ-ARCH-077"},
       {"status_id":3,"declaration_date":"2013-06-21","notification_no":"UNESCO-247"}]',
     NULL,'08:00:00','17:30:00',
     '[{"category_id":1,"fee":100,"effective_from":"2020-01-01"},
       {"category_id":2,"fee":500,"effective_from":"2020-01-01"}]',
     @site3, @st, @msg);
-- Site without a city (city_id is optional in the ER design)
CALL RegisterHeritageSite('Ajanta Caves','Rock-cut Buddhist cave monuments',-200,80.0,20.551900,75.703300,
     'Ajanta, Aurangabad district',4,NULL,5,1,4,
     '[{"status_id":1,"declaration_date":"1951-01-01","notification_no":"ASI-MH-005"},
       {"status_id":3,"declaration_date":"1983-12-01","notification_no":"UNESCO-242"}]',
     'Mon','09:00:00','17:30:00',
     '[{"category_id":1,"fee":40,"effective_from":"2020-01-01"}]',
     @site4, @st, @msg);
SELECT @site1 AS red_fort, @site2 AS taj_mahal, @site3 AS amber_fort, @site4 AS ajanta;

-- Remaining sample data (staff postings, inspections, events)
INSERT INTO StaffAssignment (staff_id, site_id, start_date, end_date, shift) VALUES
 (1, @site1, '2023-01-01', NULL, 'Morning'),
 (2, @site1, '2022-06-01', NULL, 'Morning'),
 (3, @site2, '2021-03-15', NULL, 'Night'),
 (4, @site2, '2021-09-05', NULL, 'Morning'),
 (5, @site3, '2020-02-01', NULL, 'Morning'),
 (1, @site2, '2019-01-01', '2022-12-31', 'Morning');      -- earlier posting, now ended
INSERT INTO SiteInspection (site_id, inspector_id, inspection_date, condition_rating, remarks) VALUES
 (@site1, 2, '2026-03-10', 'Fair',     'Minor cracks in the rampart plaster'),
 (@site2, 3, '2026-04-02', 'Good',     'Marble surface in good condition'),
 (@site3, 5, '2026-05-18', 'Poor',     'Water seepage in Sheesh Mahal wall'),
 (@site4, 2, '2026-06-21', 'Critical', 'Structural cracks near Cave 9 ceiling');
INSERT INTO Event (site_id, event_name, event_type, description, start_date, end_date, organizer_agency_id) VALUES
 (@site1, 'Independence Day Celebration', 'Cultural', 'Flag hoisting and cultural programme', '2027-08-15','2027-08-15',1),
 (@site3, 'Jaipur Heritage Festival',     'Festival', 'Folk music and craft fair',            '2027-01-20','2027-01-25',3);

/* ---- D1. BookTicket ------------------------------------------------------ */
-- (a) SUCCESS: price comes from TicketPricing (Indian Adult at Red Fort = 50, the 2026 price)
CALL BookTicket(1, @site1, 1, @wed, @t1, @price, @st, @msg);
SELECT @t1 AS ticket_id, @price AS looked_up_price, @st AS status, @msg AS message;
CALL BookTicket(3, @site1, 2, @wed, @t2, @price, @st, @msg);      -- foreign adult, price 600
SELECT @t2 AS ticket_id, @price AS looked_up_price, @st AS status, @msg AS message;
CALL BookTicket(2, @site2, 1, @wed, @t3, @price, @st, @msg);      -- Taj Mahal, Indian adult
CALL BookTicket(4, @site1, 3, @wed, @t4, @price, @st, @msg);      -- Student at Red Fort
-- (b) FAILURE: Red Fort is closed on Mondays -> rolled back, nothing inserted
SELECT COUNT(*) AS tickets_before FROM Ticket;
CALL BookTicket(1, @site1, 1, @mon, @tx, @price, @st, @msg);
SELECT @tx AS ticket_id, @st AS status, @msg AS message;
SELECT COUNT(*) AS tickets_after FROM Ticket;                     -- unchanged

/* ---- D2. ProcessPayment -------------------------------------------------- */
-- (a) SUCCESS: full payment on ticket 1
CALL ProcessPayment(@t1, 50.00, 'UPI', 'TXN-DEMO-001', 'Paid', @pid, @st, @msg);
SELECT @pid AS payment_id, @st AS status, @msg AS message;
-- (b) Retry scenario on ticket 2: first attempt fails, second succeeds in two parts
CALL ProcessPayment(@t2, 600.00, 'Card', 'TXN-DEMO-002A', 'Failed', @pid, @st, @msg);
SELECT @st AS status, @msg AS message;
CALL ProcessPayment(@t2, 400.00, 'Card', 'TXN-DEMO-002B', 'Paid', @pid, @st, @msg);
SELECT @st AS status, @msg AS message;                            -- partial, balance 200
CALL ProcessPayment(@t2, 200.00, 'Card', 'TXN-DEMO-002C', 'Paid', @pid, @st, @msg);
SELECT @st AS status, @msg AS message;                            -- fully paid
CALL ProcessPayment(@t3, 50.00, 'Cash', NULL, 'Paid', @pid, @st, @msg);   -- cash has no txn ref
-- (c) FAILURE 1: overpayment -> rolled back
CALL ProcessPayment(@t1, 999.00, 'UPI', 'TXN-INVALID-001', 'Paid', @pid, @st, @msg);
SELECT @st AS status, @msg AS message;
-- (d) FAILURE 2: duplicate transaction reference (UNIQUE) -> rolled back
CALL ProcessPayment(@t4, 20.00, 'UPI', 'TXN-DEMO-001', 'Paid', @pid, @st, @msg);
SELECT @st AS status, @msg AS message;
SELECT * FROM v_ticket_status ORDER BY ticket_id;

/* ---- D3. CancelTicket ---------------------------------------------------- */
-- (a) SUCCESS: refund of the amount paid on ticket 3
CALL CancelTicket(@t3, @refund, @st, @msg);
SELECT @refund AS refund_amount, @st AS status, @msg AS message;
-- (b) FAILURE: cancelling again is rejected
CALL CancelTicket(@t3, @refund, @st, @msg);
SELECT @st AS status, @msg AS message;
-- (c) FAILURE: ticket does not exist
CALL CancelTicket(99999, @refund, @st, @msg);
SELECT @st AS status, @msg AS message;
SELECT * FROM Payment WHERE ticket_id = @t3;                      -- Paid row + Refunded row (history kept)

/* ---- D4. RegisterHeritageSite (all-or-nothing across 4 tables) ------------ */
SELECT (SELECT COUNT(*) FROM HeritageSite) AS sites, (SELECT COUNT(*) FROM SiteProtection) AS prot,
       (SELECT COUNT(*) FROM VisitingHours) AS hours, (SELECT COUNT(*) FROM TicketPricing) AS prices;
-- (a) SUCCESS
CALL RegisterHeritageSite('Hawa Mahal','Palace of winds, Jaipur',1799,0.5,26.923900,75.826700,
     'Hawa Mahal Rd, Jaipur',3,3,2,2,3,
     '[{"status_id":2,"declaration_date":"1968-01-01","notification_no":"RJ-ARCH-101"}]',
     NULL,'09:00:00','17:00:00','[{"category_id":1,"fee":50,"effective_from":"2026-01-01"}]',
     @site5, @st, @msg);
SELECT @site5 AS site_id, @st AS status, @msg AS message;
-- (b) FAILURE: city 1 (Delhi) does not belong to district 3 (Jaipur) -> composite FK rejects it
CALL RegisterHeritageSite('Fake Site','Wrong city/district pair',1800,1.0,26.0,75.0,'Nowhere',3,1,2,2,3,
     '[{"status_id":2}]','Sun','09:00:00','17:00:00',
     '[{"category_id":1,"fee":10,"effective_from":"2026-01-01"}]',
     @sx, @st, @msg);
SELECT @sx AS site_id, @st AS status, @msg AS message;
-- (c) FAILURE late in the transaction: site + protection + hours inserted, then a bad price
--     category (99) fails -> EVERYTHING is rolled back, including the already-inserted site
CALL RegisterHeritageSite('Half Built Site','Fails on pricing step',1800,1.0,26.0,75.0,'Nowhere',3,3,2,2,3,
     '[{"status_id":2}]','Sun','09:00:00','17:00:00',
     '[{"category_id":99,"fee":10,"effective_from":"2026-01-01"}]',
     @sy, @st, @msg);
SELECT @sy AS site_id, @st AS status, @msg AS message;
SELECT (SELECT COUNT(*) FROM HeritageSite) AS sites, (SELECT COUNT(*) FROM SiteProtection) AS prot,
       (SELECT COUNT(*) FROM VisitingHours) AS hours, (SELECT COUNT(*) FROM TicketPricing) AS prices;
-- sites/prot/hours/prices increased only by the single successful registration (Hawa Mahal)

/* ---- D5. CreateConservationProject --------------------------------------- */
-- (a) SUCCESS: project + two funding sources, 100 percent funded
CALL CreateConservationProject(@site3, 2, 3, 'Sheesh Mahal Waterproofing',
     'Seepage repair and lime-plaster restoration', '2026-12-01', '2027-06-30', 2500000.00,
     '[{"source_id":2,"amount":1500000,"sanction_date":"2026-10-01"},
       {"source_id":4,"amount":1000000,"sanction_date":"2026-10-15"}]',
     @proj, @st, @msg);
SELECT @proj AS project_id, @st AS status, @msg AS message;
-- (b) FAILURE: allocation exceeds estimated cost -> nothing saved
CALL CreateConservationProject(@site4, 1, 4, 'Cave 9 Ceiling Stabilisation',
     'Structural reinforcement', '2026-12-01', '2027-03-31', 1000000.00,
     '[{"source_id":1,"amount":800000,"sanction_date":"2026-10-01"},
       {"source_id":3,"amount":500000,"sanction_date":"2026-10-02"}]',
     @proj2, @st, @msg);
SELECT @proj2 AS project_id, @st AS status, @msg AS message;
-- (c) FAILURE after the project row is inserted: same funding source listed twice
--     (violates PK project_id+source_id) -> the project row is rolled back too
CALL CreateConservationProject(@site4, 1, 4, 'Cave 9 Ceiling Stabilisation',
     'Structural reinforcement', '2026-12-01', '2027-03-31', 1000000.00,
     '[{"source_id":1,"amount":400000,"sanction_date":"2026-10-01"},
       {"source_id":1,"amount":300000,"sanction_date":"2026-10-02"}]',
     @proj3, @st, @msg);
SELECT @proj3 AS project_id, @st AS status, @msg AS message;
SELECT COUNT(*) AS projects_total FROM ConservationProject;        -- only the one successful project
-- (d) SUCCESS: the corrected request
CALL CreateConservationProject(@site4, 1, 4, 'Cave 9 Ceiling Stabilisation',
     'Structural reinforcement', '2026-12-01', '2027-03-31', 1000000.00,
     '[{"source_id":1,"amount":600000,"sanction_date":"2026-10-01"},
       {"source_id":3,"amount":300000,"sanction_date":"2026-10-02"}]',
     @proj4, @st, @msg);
SELECT @proj4 AS project_id, @st AS status, @msg AS message;

/* ---- D6. Supporting read queries ------------------------------------------ */
CALL SearchHeritageSite('fort');
CALL GetVisitorTicketHistory(1);
CALL GetVisitorTicketHistory(3);
CALL GetSiteSnapshot(@site1);
CALL GetSiteSnapshot(@site3);

/* ---- D7. Error investigation: every failure above is logged ---------------- */
SELECT log_id, logged_at, procedure_name, sql_state, error_no, error_message, input_summary
  FROM ErrorLog ORDER BY log_id;

/* ---- D8. Integrity checks (all should return 0 rows / 0) ------------------- */
SELECT 'Ticket without valid price lookup' AS check_name, COUNT(*) AS violations
  FROM Ticket t WHERE NOT EXISTS (SELECT 1 FROM TicketPricing p
        WHERE p.site_id=t.site_id AND p.category_id=t.category_id)
UNION ALL
SELECT 'Paid amount above ticket price', COUNT(*) FROM v_ticket_status WHERE net_paid > ticket_price
UNION ALL
SELECT 'Site without 7 visiting-hours rows', COUNT(*) FROM (
        SELECT site_id FROM VisitingHours GROUP BY site_id HAVING COUNT(*) <> 7) x
UNION ALL
SELECT 'Site without any protection row', COUNT(*) FROM HeritageSite h
        WHERE NOT EXISTS (SELECT 1 FROM SiteProtection sp WHERE sp.site_id=h.site_id)
UNION ALL
SELECT 'Project funded above cost', COUNT(*) FROM (
        SELECT cp.project_id FROM ConservationProject cp JOIN ProjectFunding pf USING (project_id)
        GROUP BY cp.project_id, cp.estimated_cost HAVING SUM(pf.amount_allocated) > cp.estimated_cost) y;

-- Table row counts
SELECT 'HeritageSite' AS tbl, COUNT(*) AS n FROM HeritageSite UNION ALL
SELECT 'SiteProtection', COUNT(*) FROM SiteProtection UNION ALL
SELECT 'VisitingHours', COUNT(*) FROM VisitingHours UNION ALL
SELECT 'TicketPricing', COUNT(*) FROM TicketPricing UNION ALL
SELECT 'Ticket', COUNT(*) FROM Ticket UNION ALL
SELECT 'Payment', COUNT(*) FROM Payment UNION ALL
SELECT 'ConservationProject', COUNT(*) FROM ConservationProject UNION ALL
SELECT 'ProjectFunding', COUNT(*) FROM ProjectFunding UNION ALL
SELECT 'ErrorLog', COUNT(*) FROM ErrorLog;
