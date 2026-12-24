// Turns a create/update/delete into a one-line, human summary for the activity feed and push.

type Row = Record<string, unknown>;

const SECTION: Record<string, string> = {
  setup_items: "Setup",
  rental_payments: "Home rental",
  bills: "Bills",
  household_expenses: "Household",
  helpers: "Helpers",
  helper_payments: "Helper pay",
  rent_terms: "Rent agreement",
  rentals: "Rented places",
  homes: "Homes",
  settlements: "Settle-ups",
};

const MONEY = new Set(["cost", "amount", "amount_paid", "amount_due", "monthly_pay", "monthly_rent"]);
const LABEL: Record<string, string> = {
  cost: "cost", amount: "amount", amount_paid: "amount paid", amount_due: "amount due", monthly_pay: "monthly pay",
  status: "status", paid_by: "paid by", bought_by: "bought by", paid_on: "paid on", item: "name", category: "category",
  details: "details", notes: "notes", priority: "priority", kind: "bill", month: "month", date: "date", role: "role",
  name: "name", nickname: "nickname", address_line: "address", city: "city", landlord_name: "landlord", landlord_phone: "landlord phone", map_url: "map pin", purchase_date: "bought on", from_date: "from", to_date: "to", monthly_rent: "rent", due_day: "pay-by day", end_date: "end", type: "type", refundable: "refundable", start_date: "start date",
};

const rupees = (v: unknown) => (v == null || v === "" ? "–" : `₹${Number(v).toLocaleString("en-IN")}`);
function monthName(m: unknown): string {
  const s = String(m ?? "");
  if (!/^\d{4}-\d{2}$/.test(s)) return s;
  const [y, mo] = s.split("-").map(Number);
  return new Date(Date.UTC(y, mo - 1, 1)).toLocaleString("en-IN", { month: "short", year: "numeric", timeZone: "UTC" });
}
const show = (k: string, v: unknown) => (MONEY.has(k) ? rupees(v) : k === "month" ? monthName(v) : v == null || v === "" ? "–" : String(v));

function label(resource: string, r: Row): string {
  switch (resource) {
    case "bills": return `${r.kind} bill (${monthName(r.month)})`;
    case "household_expenses": return `${r.item} (${monthName(r.month)})`;
    case "helper_payments": return `${r.role} pay for ${monthName(r.month)}`;
    case "helpers": return String(r.role);
    case "rent_terms": return `rent period ${r.start_date} – ${r.end_date}`;
    case "rentals": return String(r.nickname);
    case "homes": return String(r.name);
    case "settlements": return `a settle-up: ${r.from_name} paid ${r.to_name} ${rupees(r.amount)}`;
    default: return String(r.item ?? `#${r.id}`);
  }
}

function amountOf(r: Row): unknown {
  return r.amount_paid ?? r.amount ?? r.cost ?? r.amount_due ?? r.monthly_pay;
}

export function describe(actor: string, action: "added" | "updated" | "deleted", resource: string, before: Row | null, after: Row | null): string | null {
  const section = SECTION[resource] ?? resource;
  if (resource === "settlements" && action === "added" && after) return `${actor} recorded a settle-up: ${after.from_name} paid ${after.to_name} ${rupees(after.amount)}`;
  if (action === "added" && after) {
    const amt = amountOf(after);
    return `${actor} added ${label(resource, after)}${amt != null ? ` – ${rupees(amt)}` : ""} to ${section}`;
  }
  if (action === "deleted" && before) return `${actor} removed ${label(resource, before)} from ${section}`;
  if (action !== "updated" || !before || !after) return null;

  const changed = Object.keys(LABEL).filter((k) => k in after && String(before[k] ?? "") !== String(after[k] ?? ""));
  if (!changed.length) return null; // nothing visible changed (e.g. saving an unchanged form)

  // Paying something is the most common change: say it plainly.
  if (changed.includes("status") && (after.status === "PAID" || after.status === "PARTIALLY PAID")) {
    const amt = after.amount_paid ?? after.amount ?? after.amount_due;
    return `${actor} marked ${label(resource, after)} as ${String(after.status).toLowerCase()}${amt != null ? ` (${rupees(amt)})` : ""}`;
  }
  if (changed.includes("status")) return `${actor} moved ${label(resource, after)} from ${before.status} to ${after.status}`;
  const parts = changed.slice(0, 3).map((k) => `${LABEL[k]} ${show(k, before[k])} → ${show(k, after[k])}`);
  return `${actor} changed ${label(resource, after)}: ${parts.join(", ")}${changed.length > 3 ? "…" : ""}`;
}
