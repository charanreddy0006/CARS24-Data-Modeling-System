/*
    Day 4: read-only operational reporting over the Day 2 OLTP schema.
    Select CARS24DataModelingSystem as the database before running this file.
    Each SELECT returns an independent operational report; no data is changed.
    The reports intentionally return current full-history snapshots and have
    no hardcoded Day 3 cohort filters or synthetic target counts.
*/

/* 1. Current inventory by branch, inventory state, and vehicle lifecycle. */
SELECT
    b.branch_code,
    b.branch_name,
    c.city_name,
    i.status AS inventory_status,
    v.lifecycle_status AS vehicle_lifecycle_status,
    COUNT_BIG(*) AS inventory_position_count,
    COUNT(DISTINCT i.vehicle_id) AS distinct_vehicle_count,
    MIN(i.since_at) AS oldest_position_since_at,
    MAX(i.since_at) AS newest_position_since_at,
    AVG(CONVERT(DECIMAL(19, 2), DATEDIFF(DAY, i.since_at, SYSUTCDATETIME()))) AS average_position_age_days
FROM inventory.Inventory AS i
INNER JOIN vehicle.Vehicle AS v
    ON v.vehicle_id = i.vehicle_id
INNER JOIN core.Branch AS b
    ON b.branch_id = i.branch_id
INNER JOIN ref.City AS c
    ON c.city_id = b.city_id
GROUP BY
    b.branch_code,
    b.branch_name,
    c.city_name,
    i.status,
    v.lifecycle_status
ORDER BY
    c.city_name,
    b.branch_code,
    i.status,
    v.lifecycle_status;

/* 2. Acquisition pipeline record volumes by the status stored on each entity. */
SELECT
    pipeline_entity,
    entity_status,
    COUNT_BIG(*) AS record_count
FROM
(
    SELECT
        CAST('PURCHASE_OFFER' AS VARCHAR(30)) AS pipeline_entity,
        o.status AS entity_status
    FROM acquisition.PurchaseOffer AS o

    UNION ALL

    SELECT
        CAST('PURCHASE_AGREEMENT' AS VARCHAR(30)) AS pipeline_entity,
        a.status AS entity_status
    FROM acquisition.PurchaseAgreement AS a

    UNION ALL

    SELECT
        CAST('VEHICLE_ACQUISITION' AS VARCHAR(30)) AS pipeline_entity,
        CAST('RECORDED_EVENT' AS VARCHAR(20)) AS entity_status
    FROM acquisition.VehicleAcquisition AS a
) AS pipeline_rows
GROUP BY
    pipeline_entity,
    entity_status
ORDER BY
    pipeline_entity,
    entity_status;

/* 3. Listing portfolio and engagement counts, pre-aggregated to avoid fan-out. */
WITH EnquiryCounts AS
(
    SELECT
        e.listing_id,
        COUNT_BIG(*) AS enquiry_count,
        SUM(CASE WHEN e.status IN ('OPEN', 'IN_PROGRESS') THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END) AS active_enquiry_count,
        SUM(CASE WHEN e.status IN ('RESOLVED', 'CLOSED') THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END) AS closed_enquiry_count
    FROM marketplace.CustomerEnquiry AS e
    GROUP BY e.listing_id
),
ReservationCounts AS
(
    SELECT
        r.listing_id,
        COUNT_BIG(*) AS reservation_count,
        SUM(CASE WHEN r.status = 'ACTIVE' THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END) AS active_reservation_count,
        SUM(CASE WHEN r.status = 'CONVERTED' THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END) AS converted_reservation_count,
        SUM(CASE WHEN r.status IN ('RELEASED', 'EXPIRED') THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END) AS ended_reservation_count
    FROM marketplace.VehicleReservation AS r
    GROUP BY r.listing_id
)
SELECT
    l.listing_id,
    v.vin,
    b.branch_code,
    l.status AS listing_status,
    l.listed_at,
    l.closed_at,
    l.asking_price,
    l.currency_code,
    COALESCE(ec.enquiry_count, CONVERT(BIGINT, 0)) AS enquiry_count,
    COALESCE(ec.active_enquiry_count, CONVERT(BIGINT, 0)) AS active_enquiry_count,
    COALESCE(ec.closed_enquiry_count, CONVERT(BIGINT, 0)) AS closed_enquiry_count,
    COALESCE(rc.reservation_count, CONVERT(BIGINT, 0)) AS reservation_count,
    COALESCE(rc.active_reservation_count, CONVERT(BIGINT, 0)) AS active_reservation_count,
    COALESCE(rc.converted_reservation_count, CONVERT(BIGINT, 0)) AS converted_reservation_count,
    COALESCE(rc.ended_reservation_count, CONVERT(BIGINT, 0)) AS ended_reservation_count
FROM marketplace.VehicleListing AS l
INNER JOIN vehicle.Vehicle AS v
    ON v.vehicle_id = l.vehicle_id
INNER JOIN core.Branch AS b
    ON b.branch_id = l.branch_id
LEFT JOIN EnquiryCounts AS ec
    ON ec.listing_id = l.listing_id
LEFT JOIN ReservationCounts AS rc
    ON rc.listing_id = l.listing_id
ORDER BY
    l.listed_at DESC,
    l.listing_id;

/* 4. Commercial and financial activity, grouped only within matching currency/status. */
SELECT
    activity_family,
    activity_status,
    currency_code,
    COUNT_BIG(*) AS activity_count,
    SUM(amount) AS amount_total
FROM
(
    SELECT
        CAST('SALES_ORDER' AS VARCHAR(20)) AS activity_family,
        so.status AS activity_status,
        so.currency_code,
        CAST(NULL AS DECIMAL(19, 4)) AS amount
    FROM sales.SalesOrder AS so

    UNION ALL

    SELECT
        CAST('ORDER_ITEM' AS VARCHAR(20)) AS activity_family,
        CAST('RECORDED' AS VARCHAR(20)) AS activity_status,
        oi.currency_code,
        oi.sale_price AS amount
    FROM sales.SalesOrderItem AS oi

    UNION ALL

    SELECT
        CAST('PAYMENT_ATTEMPT' AS VARCHAR(20)) AS activity_family,
        p.status AS activity_status,
        p.currency_code,
        p.amount
    FROM finance.Payment AS p

    UNION ALL

    SELECT
        CAST('REFUND_ATTEMPT' AS VARCHAR(20)) AS activity_family,
        r.status AS activity_status,
        r.currency_code,
        r.amount
    FROM finance.Refund AS r
) AS financial_activity
GROUP BY
    activity_family,
    activity_status,
    currency_code
ORDER BY
    activity_family,
    currency_code,
    activity_status;

/* 5. Title-transfer and physical-delivery case detail. */
SELECT
    CAST('OWNERSHIP_TRANSFER' AS VARCHAR(24)) AS fulfillment_event,
    t.transfer_id AS event_id,
    so.order_id,
    oi.order_item_id,
    v.vehicle_id,
    v.vin,
    t.status AS event_status,
    t.from_customer_id AS responsible_from_customer_id,
    t.to_customer_id AS recipient_customer_id,
    t.submitted_at AS interval_from_at,
    t.completed_at,
    DATEDIFF(DAY, t.submitted_at, t.completed_at) AS elapsed_days
FROM delivery.OwnershipTransfer AS t
INNER JOIN sales.SalesOrderItem AS oi
    ON oi.order_item_id = t.order_item_id
INNER JOIN sales.SalesOrder AS so
    ON so.order_id = oi.order_id
INNER JOIN vehicle.Vehicle AS v
    ON v.vehicle_id = oi.vehicle_id

UNION ALL

SELECT
    CAST('VEHICLE_DELIVERY' AS VARCHAR(24)) AS fulfillment_event,
    d.delivery_id AS event_id,
    so.order_id,
    oi.order_item_id,
    v.vehicle_id,
    v.vin,
    d.status AS event_status,
    CAST(NULL AS INT) AS responsible_from_customer_id,
    d.recipient_customer_id,
    d.scheduled_at AS interval_from_at,
    d.completed_at,
    DATEDIFF(DAY, d.scheduled_at, d.completed_at) AS elapsed_days
FROM delivery.VehicleDelivery AS d
INNER JOIN sales.SalesOrderItem AS oi
    ON oi.order_item_id = d.order_item_id
INNER JOIN sales.SalesOrder AS so
    ON so.order_id = oi.order_id
INNER JOIN vehicle.Vehicle AS v
    ON v.vehicle_id = oi.vehicle_id
ORDER BY
    order_id,
    order_item_id,
    fulfillment_event,
    event_id;

/* 6. Append-only inventory movement ledger with source/destination and actor. */
SELECT
    m.movement_id,
    v.vehicle_id,
    v.vin,
    m.movement_type,
    m.occurred_at,
    m.from_branch_id,
    from_branch.branch_code AS from_branch_code,
    m.from_location_code,
    m.to_branch_id,
    to_branch.branch_code AS to_branch_code,
    m.to_location_code,
    e.employee_code AS responsible_employee_code,
    m.reason
FROM inventory.InventoryMovement AS m
INNER JOIN inventory.Inventory AS i
    ON i.inventory_id = m.inventory_id
INNER JOIN vehicle.Vehicle AS v
    ON v.vehicle_id = i.vehicle_id
LEFT JOIN core.Branch AS from_branch
    ON from_branch.branch_id = m.from_branch_id
LEFT JOIN core.Branch AS to_branch
    ON to_branch.branch_id = m.to_branch_id
LEFT JOIN core.Employee AS e
    ON e.employee_id = m.employee_id
ORDER BY
    m.occurred_at DESC,
    m.movement_id;
