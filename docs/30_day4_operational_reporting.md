# Day 4 — Operational Reporting Package

## Objective and scope

The repository's Day 3 completion material identified Day 4 planning as the next milestone but did not define a Day 4 feature. Day 1 describes a normalized OLTP lifecycle model and explicitly excludes an analytics warehouse, while its stakeholder and workflow requirements call for inventory, marketplace, finance, ownership-transfer, and delivery information. Day 4 therefore adds a small, read-only operational report pack directly over the existing Day 2 OLTP tables.

This is an evidence-based continuation of the documented business workflows. It does not create a warehouse, application, API, view, stored procedure, table, index, or new business policy. The SQL file contains six independent SELECT result sets and makes no writes. Day 1–3 implementation and data remain untouched.

## Architecture and report contents

Source: [`database/reports/day4_operational_reports.sql`](../database/reports/day4_operational_reports.sql).

| Result set | Operational question | Source entities |
|---|---|---|
| Inventory snapshot | How many current positions exist by branch, inventory status, and vehicle lifecycle, and how long have positions been in place? | `inventory.Inventory`, `vehicle.Vehicle`, `core.Branch`, `ref.City` |
| Acquisition stage volumes | How many offers and agreements exist by their stored status, and how many acquisition events are recorded? | `acquisition.PurchaseOffer`, `acquisition.PurchaseAgreement`, `acquisition.VehicleAcquisition` |
| Listing engagement | What is each listing's state, price and publication period, and how many enquiries/reservations are associated with it? | `marketplace.VehicleListing`, `CustomerEnquiry`, `VehicleReservation`, `vehicle.Vehicle`, `core.Branch` |
| Commercial and financial activity | How many order headers exist by stored status, what order-item values are recorded, and what payment/refund attempts exist by status and currency? | `sales.SalesOrder`, `sales.SalesOrderItem`, `finance.Payment`, `finance.Refund` |
| Fulfillment cases | What ownership-transfer and delivery cases exist for each order item, and what timestamps/statuses are recorded? | `delivery.OwnershipTransfer`, `delivery.VehicleDelivery`, `sales.SalesOrderItem`, `sales.SalesOrder`, `vehicle.Vehicle` |
| Inventory movement ledger | What custody movements were recorded, with source/destination branch/location and responsible employee where present? | `inventory.InventoryMovement`, `inventory.Inventory`, `vehicle.Vehicle`, `core.Branch`, `core.Employee` |

Important interpretation details:

- Listing enquiries and reservations are aggregated separately by `listing_id` before joining. This avoids multiplying counts when a listing has multiple children in both tables.
- The inventory snapshot joins the inventory vehicle, branch, and city through their key columns. `Inventory.vehicle_id` is unique in the DDL, so the joins do not multiply inventory positions. `since_at` is non-nullable; a future-dated value appears as a negative age rather than being filtered out.
- Acquisition offers and agreements are grouped by their stored status, so the constrained status values are not filtered out. Acquisition rows are counted as events because that table has no status attribute.
- The listing report uses left joins from the listing cohort so listings without enquiries or reservations remain visible with zero child counts. All constrained enquiry and reservation states are covered by the active/closed/ended buckets or the total counts.
- `RECORDED_EVENT` in the acquisition result set is a report label for rows in `VehicleAcquisition`; the schema has no acquisition status column. It is not presented as a stored status.
- Sales orders are counted by their stored status; their header has no amount column. Order-item sale prices are reported separately from payment and refund attempts. Financial totals are grouped by event family, status and currency. Payment and refund amounts include attempts in every status, so they are activity volume and not settled cash. Different currencies are never added together.
- Fulfillment elapsed days use `submitted_at` to `completed_at` for transfers and `scheduled_at` to `completed_at` for deliveries. These intervals have different operational meanings and are returned as case detail rather than combined into one performance KPI.
- Inventory movement actor and source/destination fields follow the DDL's nullability; an absent actor/endpoint is displayed as absent rather than inferred.
- Inventory age is evaluated against `SYSUTCDATETIME()` when the report runs. It is a live snapshot measure, not a persisted or reproducible historical metric.
- Movement results are ordered by event timestamp and unique `movement_id`; fulfillment results are ordered by order, order item, family, and event ID. Other grouped report rows have their complete grouping columns in their sort order; listing rows use `listing_id` as a tie-breaker.

## Files and dependencies

- `database/reports/day4_operational_reports.sql` — six read-only operational reports using existing SQL Server tables and columns.
- `tests/test_day4_operational_reports.py` — static tests for parsing, SELECT-only statement shape, named report sections, table allowlist, listing aggregation, currency/status grouping, stable ordering, and fulfillment UNION projection alignment.
- `requirements-dev.txt` — pins SQLGlot for the static SQL tests.

No database migration or new runtime service is required. The target is the existing SQL Server 2025 (17.x) database at compatibility level 170, as previously reported by the operator.

## Setup, execution, and verification

From the repository root, install the one development dependency and run the static tests:

```cmd
python -m pip install -r requirements-dev.txt
python -B -m unittest discover -s tests -v
```

The operator can then run the report pack in their normal Windows CMD session:

```cmd
sqlcmd -S "lpc:.\SQLEXPRESS" -E -C -d "CARS24DataModelingSystem" -b -i "database\reports\day4_operational_reports.sql"
```

Successful execution returns six result sets in the order above. These are informational reports, not PASS/FAIL validation gates; interpret the row values using the notes below. The operator reports the corrected revision ran successfully. Codex did not execute it against SQL Server.

The static tests check SQLGlot's T-SQL parse and selected structural invariants. They do not prove SQL Server compilation, column binding against a live catalog, permissions, query performance, or the correctness of live database values. The exact names and nullability used by the queries were cross-checked against the repository's Day 2 DDL.

## Results and status

### Latest operator-reported SQL Server run

The operator reports that the corrected report pack completed against `CARS24DataModelingSystem` using the command below, with no SQL errors and all six result sets returned:

```cmd
sqlcmd -S "lpc:.\SQLEXPRESS" -E -C -d "CARS24DataModelingSystem" -b -i "database\reports\day4_operational_reports.sql"
```

Reported row counts for that run were:

| Result set | Rows returned |
|---|---:|
| Inventory overview | 26 |
| Acquisition pipeline | 8 |
| Marketplace listing engagement | 35 |
| Commercial and financial activity | 12 |
| Ownership transfers and deliveries | 26 |
| Inventory movement history | 63 |
| **Total** | **170** |

The corrected commercial/financial output was reported to include:

| Activity family | Operator-reported source records or status groups | Amount total |
|---|---:|---|
| `SALES_ORDER` | 4 status groups: CANCELLED 3, COMPLETED 8, CONFIRMED 7, DRAFT 1 | NULL for each group; `SalesOrder` has no amount column |
| `ORDER_ITEM` | 19 source records | Reported as its own activity family |
| `PAYMENT_ATTEMPT` | 27 source records | Reported by status and currency |
| `REFUND_ATTEMPT` | 6 source records | Reported by status and currency |

The report's 12 rows are grouped activity rows, not the total number of underlying financial records. The operator also observed 32 recorded acquisition events, 35 listings, INR payment/refund activity, completed and unresolved fulfillment cases, and receipt/transfer/dispatch movement history. These are operator-supplied runtime observations; Codex did not connect to SQL Server or independently inspect the result rows.

The earlier report revision returned 8 rows for result set 4 and 166 rows overall. Those figures are superseded by the corrected run above and must not be used as the current result.

### Evidence types and verification status

- **Operator runtime evidence:** the latest corrected SQL Server run and the six row counts above were supplied by the operator. Codex did not run SQL Server tests.
- **Source-level review:** all six queries were reviewed against the Day 2 DDL. The commercial/financial result set now includes a separate sales-order header family, grouped by stored status and currency, with NULL amount because `SalesOrder` has no amount column.
- **Static SQL parsing:** SQLGlot's T-SQL parser is exercised by the Python test suite. This is static parse evidence, not SQL Server compilation.
- **Static Python tests:** **7 tests passed** with `python -B -m unittest discover -s tests -v`.
- **Independent database assertions:** none were added. These result sets are descriptive and have no independent expected business totals; adding guessed assertions would be misleading. The operator review checklist below is the appropriate check for the outputs.

The review identified and corrected the missing order-header family before the latest operator run. No other source-level defect remains in the reviewed scope.

### Operator review checklist for the corrected revision

1. Inventory: check the grouping dimensions and counts; treat negative age as a future-dated `since_at` to investigate, not a dropped row.
2. Acquisition: distinguish offer and agreement statuses from recorded acquisition-event volume; compare totals to the intended operational snapshot.
3. Marketplace: confirm one row per listing and compare enquiry/reservation totals with their corresponding source statuses; listings without child activity should remain visible with zero counts.
4. Commercial/finance: confirm `SALES_ORDER`, `ORDER_ITEM`, `PAYMENT_ATTEMPT`, and `REFUND_ATTEMPT` appear as separate families. Order headers have a NULL amount by design; never interpret attempt totals as settled cash or combine different currencies.
5. Fulfillment: confirm transfer and delivery rows remain distinguishable and incomplete events retain NULL completion/elapsed values.
6. Movement history: inspect receipt, transfer, and dispatch rows with their actual nullable endpoints and employee references.

The corrected runtime counts above supersede the earlier revision's counts.

**Day 4 status: COMPLETE.** The corrected report source has operator-reported successful SQL Server execution, the source-level review is complete, and the seven static tests pass. SQL Server evidence remains explicitly attributed to the operator.

## Limitations and next milestone

The report pack scans full current tables and has no date or branch parameters; its query performance has not been assessed. It is not an analytics warehouse, accounting ledger, reconciliation assertion, or substitute for the Day 3 final validator. Any production reporting needs would require workload measurements, access controls, privacy/retention policy, and confirmed KPI definitions.

The logical next milestone is to define least-privilege access, privacy, and retention requirements for operational users before adding an application/API or broader analytics layer. Those policies need stakeholder input and are not silently assumed here.
