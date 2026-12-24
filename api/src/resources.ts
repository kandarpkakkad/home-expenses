// Tables exposed through the generic CRUD API. Only listed columns can be written,
// so request bodies can never inject column names into SQL.

export type ColType = "text" | "int" | "bool" | "date" | "month";

export interface Resource {
  table: string;
  columns: Record<string, ColType>;
  required: string[];
  orderBy: string;
  monthColumn?: string; // supports ?month=YYYY-MM filtering
}

export const RESOURCES: Record<string, Resource> = {
  rent_terms: {
    table: "rent_terms",
    columns: { start_date: "date", end_date: "date", monthly_rent: "int", due_day: "int", notes: "text" },
    required: ["start_date", "end_date", "monthly_rent", "due_day"],
    orderBy: "start_date",
  },
  setup_items: {
    table: "setup_items",
    columns: { item: "text", status: "text", cost: "int", details: "text", category: "text", priority: "text", bought_by: "text", notes: "text" },
    required: ["item"],
    orderBy: "item COLLATE NOCASE",
  },
  rental_payments: {
    table: "rental_payments",
    columns: { item: "text", type: "text", refundable: "bool", from_date: "date", to_date: "date", amount: "int", amount_paid: "int", status: "text", paid_on: "date", paid_by: "text", notes: "text" },
    required: ["item", "type"],
    orderBy: "COALESCE(from_date, '9999') , id",
  },
  bills: {
    table: "bills",
    columns: { month: "month", kind: "text", amount: "int", paid_on: "date", paid_by: "text", notes: "text" },
    required: ["month", "kind", "amount"],
    orderBy: "month, kind",
    monthColumn: "month",
  },
  household_expenses: {
    table: "household_expenses",
    columns: { month: "month", date: "date", item: "text", details: "text", category: "text", amount: "int", paid_by: "text", notes: "text" },
    required: ["month", "item"],
    orderBy: "month, COALESCE(date, '9999'), id",
    monthColumn: "month",
  },
  helpers: {
    table: "helpers",
    columns: { role: "text", name: "text", monthly_pay: "int", due_day: "int", start_date: "date", notes: "text" },
    required: ["role"],
    orderBy: "id",
  },
  helper_payments: {
    table: "helper_payments",
    columns: { month: "month", role: "text", amount_due: "int", amount_paid: "int", status: "text", paid_on: "date", paid_by: "text", notes: "text" },
    required: ["month", "role"],
    orderBy: "month, role",
    monthColumn: "month",
  },
};

export class BadRequest extends Error {}

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const MONTH_RE = /^\d{4}-\d{2}$/;

/** Validate and coerce one value. Empty strings become NULL. */
function coerce(name: string, type: ColType, v: unknown): string | number | null {
  if (v === undefined || v === null || v === "") return null;
  switch (type) {
    case "int": {
      const n = typeof v === "number" ? v : Number(String(v).replace(/[₹,\s]/g, ""));
      if (!Number.isFinite(n)) throw new BadRequest(`${name} must be a number`);
      return Math.round(n);
    }
    case "bool":
      return v === true || v === 1 || v === "1" || v === "true" ? 1 : 0;
    case "date":
      if (typeof v !== "string" || !DATE_RE.test(v)) throw new BadRequest(`${name} must be YYYY-MM-DD`);
      return v;
    case "month":
      if (typeof v !== "string" || !MONTH_RE.test(v)) throw new BadRequest(`${name} must be YYYY-MM`);
      return v;
    default:
      return String(v).trim() || null;
  }
}

/** Pick allowed columns from a body. With `full`, required columns must be present. */
export function cleanBody(res: Resource, body: unknown, full: boolean): Record<string, string | number | null> {
  if (!body || typeof body !== "object") throw new BadRequest("Expected a JSON object");
  const out: Record<string, string | number | null> = {};
  for (const [k, v] of Object.entries(body as Record<string, unknown>)) {
    const type = res.columns[k];
    if (type) out[k] = coerce(k, type, v);
  }
  for (const r of res.required) {
    if (full && out[r] == null) throw new BadRequest(`${r} is required`);
    if (!full && r in out && out[r] == null) throw new BadRequest(`${r} can't be empty`);
  }
  return out;
}
