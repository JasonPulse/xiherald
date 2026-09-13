-- Grant the Herald read-only access to exactly the tables it reads.
--
-- Run this against the game database as root. Nothing here is idempotent-
-- unsafe: re-running it is harmless.
--
-- Set the password to match the Kubernetes secret before running.

CREATE USER IF NOT EXISTS 'xiherald'@'%' IDENTIFIED BY 'CHANGE_ME';

-- Character identity, progression and location.
GRANT SELECT ON xidb.chars            TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_stats       TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_look        TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_jobs        TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_exp         TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_job_points  TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_skills      TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_profile     TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_points      TO 'xiherald'@'%';
GRANT SELECT ON xidb.char_history     TO 'xiherald'@'%';

-- Appearance. char_look (granted above) holds model ids; char_style holds item
-- ids, mapped through item_equipment.MId when the character is style-locked.
GRANT SELECT ON xidb.char_style       TO 'xiherald'@'%';
GRANT SELECT (itemId, MId) ON xidb.item_equipment TO 'xiherald'@'%';

-- Equipped gear. char_equip points at a container and slot, so the item id
-- comes from joining char_inventory, which is why itemId is granted below.
--
-- char_equip_saved was tried first to avoid that. It is written only on a job
-- change, so it shows whatever the character wore the last time they left that
-- job, which in practice meant showing players gear they did not recognise.
GRANT SELECT ON xidb.char_equip  TO 'xiherald'@'%';
GRANT SELECT (itemid, name) ON xidb.item_basic TO 'xiherald'@'%';

-- Reference tables for skill caps and zone names.
GRANT SELECT ON xidb.skill_caps       TO 'xiherald'@'%';
GRANT SELECT ON xidb.zone_settings    TO 'xiherald'@'%';

-- Who is logged in. One row per online character.
GRANT SELECT ON xidb.accounts_sessions TO 'xiherald'@'%';

-- The Herald reads gil, which lives in the inventory at location 0 slot 0.
-- A column grant keeps the rest of every character's inventory out of reach.
-- itemId is needed to resolve equipped gear through char_equip. It widens what
-- the Herald can see from "gil only" to every item id a character holds, which
-- is the price of showing live equipment rather than a stale job-change
-- snapshot.
GRANT SELECT (charid, location, slot, quantity, itemId) ON xidb.char_inventory TO 'xiherald'@'%';

-- Portraits live in their own database, and this is the only place the Herald
-- has write access. Keeping it out of xidb is what preserves the read-only
-- guarantee over game data.
CREATE DATABASE IF NOT EXISTS xiportraits;
GRANT ALL PRIVILEGES ON xiportraits.* TO 'xiherald'@'%';

FLUSH PRIVILEGES;

-- Confirm the result:
--   SHOW GRANTS FOR 'xiherald'@'%';
