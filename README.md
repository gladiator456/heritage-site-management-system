# Heritage Site Management System for India

A centralized, normalized MySQL database for managing heritage sites across India: site records, locations, protection status, staff, visitor ticketing and payments, conservation projects with funding, and events.

Built as a course project for Database Management Systems (DBMS) at IIT Jammu. Instructor: Dr. Mrinmoy Bhattacharjee.

## Problem

India has 40+ UNESCO World Heritage Sites and thousands of ASI- and state-protected monuments, but the information is scattered across paper records, spreadsheets and disconnected departmental systems. This project models a single reliable database that supports administration, conservation and tourism operations together.

## Features

- **23-table normalized schema** (19 entities, 4 associative tables) with primary keys, foreign keys, `CHECK` and `UNIQUE` constraints
- **Composite foreign key** `(city_id, district_id)` on `HeritageSite`, so a site's city must belong to its district
- **Many-to-many modelling** for site protection (ASI / State / UNESCO / Unprotected), staff assignments over time, time-dependent ticket pricing and project funding sources
- **5 transactional stored procedures** with input validation, rollback on failure and error logging
- **Concurrency safety**: payment and cancellation lock the ticket row with `SELECT ... FOR UPDATE`, so simultaneous requests cannot overpay or double-cancel
- A reporting view (`v_ticket_status`), 3 read-only helper procedures and a re-runnable demo with success and failure cases plus integrity checks

## ER diagram

**Part 1: Site core**

![ER Diagram Part 1](docs/er-diagram-part1.png)

**Part 2: Operations**

![ER Diagram Part 2](docs/er-diagram-part2.png)

## Schema overview

| Area | Tables |
|---|---|
| Location | `State`, `District`, `City` |
| Heritage site core | `SiteType`, `Era`, `ProtectionStatus`, `ManagingAgency`, `HeritageSite`, `SiteProtection`, `VisitingHours`, `SiteInspection` |
| Staff | `Staff`, `StaffAssignment` |
| Visitors and ticketing | `Visitor`, `TicketCategory`, `TicketPricing`, `Ticket`, `Payment` |
| Conservation and funding | `Contractor`, `ConservationProject`, `FundingSource`, `ProjectFunding` |
| Events | `Event` |

Plus one support table, `ErrorLog`, and the view `v_ticket_status`.

## Stored procedures

| Procedure | Purpose |
|---|---|
| `BookTicket` | Validates visitor, site, category, visit date and weekly off, looks up the price and creates a ticket |
| `ProcessPayment` | Records a payment against a ticket (locks the ticket row, rejects overpayment and expired or cancelled tickets) |
| `CancelTicket` | Cancels a ticket and handles the refund (locks the ticket row, rejects past visits and repeat cancellations) |
| `RegisterHeritageSite` | Creates a site with its protection status(es) and visiting hours in one transaction |
| `CreateConservationProject` | Creates a project with its funding sources, validating cost and dates |
| `SearchHeritageSite`, `GetVisitorTicketHistory`, `GetSiteSnapshot` | Read-only helpers |

Every write procedure runs as a single transaction. On any validation error (`SIGNAL`) or SQL error, an exit handler rolls back, then writes a row to `ErrorLog` so no partial data remains and the failure is still recorded.

## How to run

Requirements: MySQL 8.0+ (tested in MySQL Workbench).

```bash
mysql -u root -p < heritage_site_management.sql
```

Or open the script in MySQL Workbench and run it top to bottom.

The script drops and recreates the `heritage_site_management` database, so it can be re-run at any time and every demo starts from the same clean state.

### Script structure

1. **Schema**: the 23 tables
2. **Support objects**: `ErrorLog` and `v_ticket_status`
3. **Reference data**: lookup and master data
4. **Prototype functions**: the stored procedures
5. **Demo**: a success run and a deliberate failure run for each procedure, followed by integrity checks

## Design decisions

- **Normalization**: location, types, eras, agencies, categories, contractors and funding sources live in their own tables to avoid redundancy and update anomalies.
- **Associative tables** hold relationship data that changes over time (`StaffAssignment`, `TicketPricing` with `effective_from`, `ProjectFunding`).
- **Payments are separate from tickets** (1:N) to allow retries, partial payments and payment-status history.
- **Optional attributes** (`city_id`, `actual_end_date`, `organizer_agency_id`) are nullable where the data may be unavailable.
- **All-or-nothing writes** via transactions, with errors logged after rollback so the log
