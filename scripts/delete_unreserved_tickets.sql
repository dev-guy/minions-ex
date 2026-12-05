-- Preserve tickets with any directory reservation, including released reservations.
-- Deletes other tickets and their dependent work items, reviews, PR records and history.
BEGIN;

-- Prevent concurrent reservation or workflow writes while choosing and deleting rows.
LOCK TABLE tickets, work_items, work_item_tickets, reservations, workflow_events, review_cycles, pull_requests
  IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE tickets_to_delete ON COMMIT DROP AS
SELECT t.id
FROM tickets t
WHERE NOT EXISTS (
  SELECT 1
  FROM work_items wi
  JOIN reservations r ON r.work_item_id = wi.id
  WHERE wi.ticket_id = t.id
)
AND NOT EXISTS (
  SELECT 1
  FROM work_item_tickets wit
  JOIN reservations r ON r.work_item_id = wit.work_item_id
  WHERE wit.ticket_id = t.id
);

CREATE TEMP TABLE items_to_delete ON COMMIT DROP AS
SELECT wi.id
FROM work_items wi
JOIN tickets_to_delete t ON t.id = wi.ticket_id;

DELETE FROM workflow_events WHERE work_item_id IN (SELECT id FROM items_to_delete);
DELETE FROM review_cycles WHERE work_item_id IN (SELECT id FROM items_to_delete);
DELETE FROM pull_requests WHERE work_item_id IN (SELECT id FROM items_to_delete);
DELETE FROM work_item_tickets
WHERE work_item_id IN (SELECT id FROM items_to_delete)
   OR ticket_id IN (SELECT id FROM tickets_to_delete);
DELETE FROM work_items WHERE id IN (SELECT id FROM items_to_delete);
DELETE FROM tickets WHERE id IN (SELECT id FROM tickets_to_delete);

COMMIT;
