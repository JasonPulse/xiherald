package xidb

import (
	"context"
	"fmt"
	"strconv"
	"strings"
	"unicode"
)

// Equipped gear, read live from char_equip.
//
// char_equip is an indirection rather than a list of items: it stores
// (equipslotid -> containerid, slotid), and the item id comes from joining
// char_inventory on that container and slot. That join is why the Herald needs
// itemId on char_inventory.
//
// The obvious cheaper source, char_equip_saved, is not the live set and cannot
// be made into one. charutils::SaveJobChangeGear writes it only on a job
// change, so a row is whatever the character wore the last time they left that
// job. On a character with sixteen job sets stored, that snapshot can be years
// stale and bears no relation to what they are wearing now. It was tried first
// to avoid widening the inventory grant and it showed players gear they did not
// recognise.

// EquipSlots are the sixteen equipment slots in xi.slot order. The column name
// is retained because equipslotid in char_equip is the index into this list.
var EquipSlots = []struct {
	Column string
	Label  string
}{
	{"main", "Main"},
	{"sub", "Sub"},
	{"ranged", "Ranged"},
	{"ammo", "Ammo"},
	{"head", "Head"},
	{"body", "Body"},
	{"hands", "Hands"},
	{"legs", "Legs"},
	{"feet", "Feet"},
	{"neck", "Neck"},
	{"waist", "Waist"},
	{"ear1", "Earring"},
	{"ear2", "Earring"},
	{"ring1", "Ring"},
	{"ring2", "Ring"},
	{"back", "Back"},
}

// EquipPiece is one filled slot.
type EquipPiece struct {
	Slot   string
	Label  string
	ItemID int
	Name   string
}

// Loadout is a character's currently equipped gear.
type Loadout struct {
	JobID   int
	Job     string
	JobName string
	Pieces  []EquipPiece
}

func (l Loadout) Empty() bool { return len(l.Pieces) == 0 }

// smallWords stay lowercase inside an item name.
var smallWords = map[string]bool{
	"of": true, "the": true, "and": true, "in": true, "a": true, "de": true,
}

// ItemDisplayName turns item_basic.name into something readable.
//
// The database stores names lowercased with underscores and with punctuation
// stripped: kirins_osode is really "Kirin's Osode". The apostrophe cannot be
// recovered here the way it can for zone names, because those kept a capital
// letter at the seam (dOria) and these do not. A possessive heuristic on a
// trailing 's' would render brass_cap as "Bras's Cap", so nothing is guessed:
// the name comes out as "Kirins Osode", which is wrong in a way a reader can
// see through rather than wrong in a way that looks authoritative.
func ItemDisplayName(raw string) string {
	if raw == "" {
		return ""
	}

	words := strings.Split(raw, "_")
	out := make([]string, 0, len(words))

	for i, w := range words {
		if w == "" {
			continue
		}
		// Upgrade markers and numerals are already correct as written.
		if w[0] == '+' || isRomanNumeral(w) {
			out = append(out, strings.ToUpper(w))
			continue
		}
		if i > 0 && smallWords[w] {
			out = append(out, w)
			continue
		}
		r := []rune(w)
		r[0] = unicode.ToUpper(r[0])
		out = append(out, string(r))
	}

	return strings.Join(out, " ")
}

func isRomanNumeral(w string) bool {
	if w == "" {
		return false
	}
	for _, r := range w {
		switch unicode.ToLower(r) {
		case 'i', 'v', 'x':
		default:
			return false
		}
	}
	return true
}

// Loadout reads the gear a character currently has equipped.
//
// char_equip holds one row per filled slot pointing at a container and slot in
// char_inventory, so the item id needs the join. Rows for containers the
// character no longer holds simply do not join and drop out, which is the
// correct result: the slot is not really filled.
func (db *DB) Loadout(ctx context.Context, charID, jobID int) (Loadout, error) {
	key := "loadout:" + strconv.Itoa(charID)

	return cached(db.cache, key, func() (Loadout, error) {
		out := Loadout{JobID: jobID, Job: JobShort(jobID), JobName: JobFull(jobID)}

		rows, err := db.sql.QueryContext(ctx,
			`SELECT e.equipslotid, i.itemId
			 FROM char_equip e
			 JOIN char_inventory i
			   ON i.charid = e.charid
			  AND i.location = e.containerid
			  AND i.slot = e.slotid
			 WHERE e.charid = ?
			 ORDER BY e.equipslotid`, charID)
		if err != nil {
			return out, fmt.Errorf("loadout %d: %w", charID, err)
		}
		defer rows.Close()

		type filled struct {
			slot   int
			itemID int
		}

		var found []filled
		ids := make([]int, 0, len(EquipSlots))

		for rows.Next() {
			var slot, itemID int
			if err := rows.Scan(&slot, &itemID); err != nil {
				return out, fmt.Errorf("loadout scan: %w", err)
			}
			// 65535 is the empty-inventory sentinel, not an item.
			if itemID == 0 || itemID == 65535 || slot < 0 || slot >= len(EquipSlots) {
				continue
			}
			found = append(found, filled{slot: slot, itemID: itemID})
			ids = append(ids, itemID)
		}
		if err := rows.Err(); err != nil {
			return out, err
		}

		names, err := db.itemNames(ctx, ids)
		if err != nil {
			return out, err
		}

		for _, f := range found {
			name := names[f.itemID]
			if name == "" {
				// An id with no item_basic row still tells the reader a slot is
				// filled, which beats hiding it.
				name = fmt.Sprintf("Item #%d", f.itemID)
			}
			out.Pieces = append(out.Pieces, EquipPiece{
				Slot:   EquipSlots[f.slot].Column,
				Label:  EquipSlots[f.slot].Label,
				ItemID: f.itemID,
				Name:   name,
			})
		}

		return out, nil
	})
}

// itemNames resolves ids to display names in one round trip.
func (db *DB) itemNames(ctx context.Context, ids []int) (map[int]string, error) {
	wanted := make([]any, 0, len(ids))
	seen := map[int]bool{}
	for _, id := range ids {
		if id != 0 && !seen[id] {
			seen[id] = true
			wanted = append(wanted, id)
		}
	}

	out := map[int]string{}
	if len(wanted) == 0 {
		return out, nil
	}

	placeholders := strings.TrimSuffix(strings.Repeat("?,", len(wanted)), ",")
	rows, err := db.sql.QueryContext(ctx,
		`SELECT itemid, name FROM item_basic WHERE itemid IN (`+placeholders+`)`,
		wanted...)
	if err != nil {
		return out, fmt.Errorf("item names: %w", err)
	}
	defer rows.Close()

	for rows.Next() {
		var id int
		var raw string
		if err := rows.Scan(&id, &raw); err != nil {
			return out, fmt.Errorf("item name scan: %w", err)
		}
		out[id] = ItemDisplayName(raw)
	}

	return out, rows.Err()
}
