-- One address per home. A rented home's address and map pin are kept the same on the home and on
-- its current rental (the app writes both from either place). Fill whichever side is empty today:
-- people entered the address on the home (Settings) while the Rent tab read the rental.
UPDATE rentals SET
  address_line = COALESCE(address_line, (SELECT h.address_line FROM homes h WHERE h.id = rentals.home_id)),
  area         = COALESCE(area,         (SELECT h.area         FROM homes h WHERE h.id = rentals.home_id)),
  city         = COALESCE(city,         (SELECT h.city         FROM homes h WHERE h.id = rentals.home_id)),
  pincode      = COALESCE(pincode,      (SELECT h.pincode      FROM homes h WHERE h.id = rentals.home_id)),
  map_url      = COALESCE(map_url,      (SELECT h.map_url      FROM homes h WHERE h.id = rentals.home_id))
WHERE (SELECT COUNT(*) FROM rentals r2 WHERE r2.home_id = rentals.home_id) = 1;

UPDATE homes SET
  address_line = COALESCE(address_line, (SELECT r.address_line FROM rentals r WHERE r.home_id = homes.id ORDER BY r.id DESC LIMIT 1)),
  area         = COALESCE(area,         (SELECT r.area         FROM rentals r WHERE r.home_id = homes.id ORDER BY r.id DESC LIMIT 1)),
  city         = COALESCE(city,         (SELECT r.city         FROM rentals r WHERE r.home_id = homes.id ORDER BY r.id DESC LIMIT 1)),
  pincode      = COALESCE(pincode,      (SELECT r.pincode      FROM rentals r WHERE r.home_id = homes.id ORDER BY r.id DESC LIMIT 1)),
  map_url      = COALESCE(map_url,      (SELECT r.map_url      FROM rentals r WHERE r.home_id = homes.id ORDER BY r.id DESC LIMIT 1))
WHERE ownership = 'rented';
