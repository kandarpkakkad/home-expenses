// The Summary, computed the same way the old workbook did:
// - Setup counts everything priced; "spent" = ORDERED or RECEIVED.
// - Rent and helper pay count only once PAID or PARTIALLY PAID; one-time rental items count in full.
// - Bills and household expenses count as entered.
// - The fair split leaves out the refundable deposit and compares each person's
//   "paid + to pay" with their income share of the total.

const PAID = `('PAID','PARTIALLY PAID')`;

type Row = Record<string, unknown>;
const num = (v: unknown) => (typeof v === "number" ? v : Number(v ?? 0) || 0);

function byWho(rows: Row[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const r of rows) if (r.who) out[String(r.who)] = (out[String(r.who)] ?? 0) + num(r.v);
  return out;
}
function byMonth(rows: Row[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const r of rows) if (r.m) out[String(r.m)] = num(r.v);
  return out;
}
function monthsBetween(start: string, end: string): string[] {
  const out: string[] = [];
  let [y, m] = start.split("-").map(Number);
  const [ey, em] = end.split("-").map(Number);
  while (y < ey || (y === ey && m <= em)) {
    out.push(`${y}-${String(m).padStart(2, "0")}`);
    if (++m > 12) { m = 1; y++; }
  }
  return out;
}

export async function buildSummary(db: D1Database) {
  const q = (sql: string) => db.prepare(sql);
  const res = await db.batch([
    /* 0 */ q(`SELECT display_name, income_share FROM users ORDER BY income_share DESC, id`),
    /* 1 */ q(`SELECT key, value FROM settings`),
    /* 2 */ q(`SELECT COALESCE(SUM(cost),0) total, COALESCE(SUM(CASE WHEN status IN ('ORDERED','RECEIVED') THEN cost END),0) paid FROM setup_items`),
    /* 3 */ q(`SELECT COALESCE(SUM(CASE WHEN type='One-time' THEN amount WHEN status IN ${PAID} THEN amount END),0) total,
                     COALESCE(SUM(amount_paid),0) paid,
                     COALESCE(SUM(CASE WHEN refundable=1 THEN amount END),0) deposit FROM rental_payments`),
    /* 4 */ q(`SELECT COALESCE(SUM(amount),0) total FROM bills`),
    /* 5 */ q(`SELECT COALESCE(SUM(amount),0) total FROM household_expenses`),
    /* 6 */ q(`SELECT COALESCE(SUM(CASE WHEN p.status IN ${PAID} THEN COALESCE(p.amount_due,h.monthly_pay) END),0) total,
                     COALESCE(SUM(p.amount_paid),0) paid
              FROM helper_payments p LEFT JOIN helpers h ON h.role = p.role`),
    // money actually paid, per person
    /* 7 */ q(`SELECT bought_by who, SUM(cost) v FROM setup_items WHERE status IN ('ORDERED','RECEIVED') GROUP BY bought_by`),
    /* 8 */ q(`SELECT paid_by who, SUM(amount_paid) v FROM rental_payments GROUP BY paid_by`),
    /* 9 */ q(`SELECT paid_by who, SUM(amount) v FROM bills GROUP BY paid_by`),
    /*10 */ q(`SELECT paid_by who, SUM(amount) v FROM household_expenses GROUP BY paid_by`),
    /*11 */ q(`SELECT paid_by who, SUM(amount_paid) v FROM helper_payments GROUP BY paid_by`),
    // paid + to pay, per person (fair split; refundable deposit left out)
    /*12 */ q(`SELECT bought_by who, SUM(cost) v FROM setup_items GROUP BY bought_by`),
    /*13 */ q(`SELECT paid_by who, SUM(CASE WHEN refundable=1 THEN 0 WHEN type='One-time' THEN amount WHEN status IN ${PAID} THEN amount ELSE 0 END) v
              FROM rental_payments GROUP BY paid_by`),
    /*14 */ q(`SELECT p.paid_by who, SUM(CASE WHEN p.status IN ${PAID} THEN COALESCE(p.amount_due,h.monthly_pay) ELSE 0 END) v
              FROM helper_payments p LEFT JOIN helpers h ON h.role = p.role GROUP BY p.paid_by`),
    // monthly running costs (paid)
    /*15 */ q(`SELECT substr(from_date,1,7) m, SUM(amount_paid) v FROM rental_payments WHERE type='Rent' GROUP BY m`),
    /*16 */ q(`SELECT month m, SUM(amount) v FROM bills GROUP BY month`),
    /*17 */ q(`SELECT month m, SUM(amount) v FROM household_expenses GROUP BY month`),
    /*18 */ q(`SELECT month m, SUM(amount_paid) v FROM helper_payments GROUP BY month`),
    /*19 */ q(`SELECT COALESCE(category,'Other') category, SUM(cost) cost FROM setup_items WHERE cost > 0 GROUP BY 1 ORDER BY 2 DESC`),
  ]);
  const rows = (i: number) => (res[i].results ?? []) as Row[];
  const one = (i: number) => rows(i)[0] ?? {};

  const people = rows(0).map((r) => ({ name: String(r.display_name), share: num(r.income_share) }));
  const settings = Object.fromEntries(rows(1).map((r) => [String(r.key), String(r.value)]));

  const line = (key: string, label: string, total: number, paid: number) => ({ key, label, total, paid, toPay: total - paid });
  const bills = num(one(4).total), household = num(one(5).total);
  const expenses = [
    line("setup", "One-time setup", num(one(2).total), num(one(2).paid)),
    line("rental", "Home rental", num(one(3).total), num(one(3).paid)),
    line("bills", "Bills & utilities", bills, bills),
    line("household", "Household expenses", household, household),
    line("helpers", "Helpers", num(one(6).total), num(one(6).paid)),
  ];
  const grand = expenses.reduce((a, e) => ({ total: a.total + e.total, paid: a.paid + e.paid }), { total: 0, paid: 0 });
  const deposit = num(one(3).deposit);

  const paidMaps = { setup: byWho(rows(7)), rental: byWho(rows(8)), bills: byWho(rows(9)), household: byWho(rows(10)), helpers: byWho(rows(11)) };
  const paidBy = people.map((p) => {
    const parts = Object.fromEntries(Object.entries(paidMaps).map(([k, m]) => [k, m[p.name] ?? 0])) as Record<string, number>;
    return { name: p.name, ...parts, total: Object.values(parts).reduce((a, b) => a + b, 0) };
  });

  const committedMaps = [byWho(rows(12)), byWho(rows(13)), paidMaps.bills, paidMaps.household, byWho(rows(14))];
  const base = grand.total - deposit;
  const split = people.map((p) => {
    const committed = committedMaps.reduce((a, m) => a + (m[p.name] ?? 0), 0);
    const fair = Math.round(base * p.share);
    return { name: p.name, share: p.share, fairShare: fair, committed, over: committed - fair };
  });
  const shareTotal = people.reduce((a, p) => a + p.share, 0);
  const unassigned = base - split.reduce((a, s) => a + s.committed, 0);

  // Someone owes only once a person has gone over their share of the total.
  let settlement: { status: "settled" | "owes" | "bad_shares"; from?: string; to?: string; amount?: number };
  const over = [...split].sort((a, b) => b.over - a.over)[0];
  if (Math.abs(shareTotal - 1) > 0.0001) settlement = { status: "bad_shares" };
  else if (over && over.over >= 1) {
    const debtor = [...split].filter((s) => s.name !== over.name).sort((a, b) => a.over - b.over)[0];
    settlement = { status: "owes", from: debtor?.name, to: over.name, amount: over.over };
  } else settlement = { status: "settled" };

  const rent = byMonth(rows(15)), billsM = byMonth(rows(16)), houseM = byMonth(rows(17)), helpM = byMonth(rows(18));
  const months = monthsBetween((settings.agreement_start ?? "2026-12").slice(0, 7), (settings.agreement_end ?? "2027-11").slice(0, 7))
    .map((m) => {
      const r = { month: m, rent: rent[m] ?? 0, bills: billsM[m] ?? 0, household: houseM[m] ?? 0, helpers: helpM[m] ?? 0 };
      return { ...r, total: r.rent + r.bills + r.household + r.helpers };
    });

  return {
    expenses,
    grandTotal: grand.total,
    grandPaid: grand.paid,
    grandToPay: grand.total - grand.paid,
    refundableDeposit: deposit,
    costExclDeposit: base,
    paidBy,
    fairSplit: { base, people: split, unassigned, settlement },
    monthly: months,
    setupByCategory: rows(19).map((r) => ({ category: String(r.category), cost: num(r.cost) })),
  };
}
