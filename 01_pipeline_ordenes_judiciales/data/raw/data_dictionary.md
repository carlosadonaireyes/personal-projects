# Data Dictionary — Ops Defense Technical Case

All data in this folder is **synthetic**. Any resemblance to real people is coincidental.
CURP/RFC values follow the correct *format* but are fabricated. Nothing here is real PII.

> **You do NOT need any regulatory / AML / KYC background to solve this case.**
> Everything you need to know about the domain is stated in the "Domain assumptions"
> box below. Treat those as fixed rules of the exercise.

---

## Domain assumptions (given — do not research)

- **The team receives "orders"** (`judicial_orders.csv`) from authorities. Each order is a
  block of unstructured Spanish legal text (`raw_text_es`) that names one or more **subjects**
  (people) and asks the bank to do something within a deadline.
- **Three order types** appear in the text:
  - **Freeze** (*aseguramiento / bloqueo*): block the matching customer's accounts and report
    their recent movements.
  - **Info** (*información*): send records/movements for the matching customer. No blocking.
  - **Unfreeze** (*desbloqueo*): reverse a previous freeze. These reference a **prior order id**.
- **A "match"** means linking a subject named in an order to a row in `customers.csv`.
- **Errors are not symmetric** (this is the whole point of the exercise, and it is a *technical*
  judgment, not a legal one):
  - **False positive** (acting on the wrong customer) = you blocked an innocent person's money.
  - **False negative** (missing a real subject) = the order went unfulfilled past its deadline.
  - You decide how your system should behave given this asymmetry.
- **Cash-reporting assumption:** for this exercise, assume a single cash deposit of
  **≥ 10,000 MXN** would normally trigger a routine cash report. Repeated deposits *just under*
  that line are a classic "structuring" signal worth flagging. (You are told this so you don't
  need outside knowledge — the skill being tested is whether you *detect the pattern in data*.)
- **SLA:** each order states a deadline (e.g., "3 días hábiles", "48 horas", "inmediata").
  Some are same-day. Assume breaching a deadline is costly.

---

## `customers.csv` — ~25,000 rows

| column | type | notes |
|---|---|---|
| `customer_id` | string | Primary key, format `NU-00000001`. |
| `full_name` | string | Uppercase. **Some names contain accents/ñ** (e.g., `PEÑA`, `GÓMEZ`); many do not. |
| `curp` | string | 18-char national ID (format only). **~3% are blank** (data-quality gaps). |
| `rfc` | string | 13-char tax ID (format only). **A minority are malformed** (wrong length). |
| `birth_date` | date | ISO `YYYY-MM-DD`. |
| `sex` | string | `H` / `M`. |
| `state_code` | string | 2-letter Mexican state code (e.g., `JC`=Jalisco, `DF`=CDMX, `NL`=Nuevo León). |
| `account_status` | string | `active` / `dormant` / `restricted`. |
| `account_open_date` | date | ISO. |
| `kyc_risk_tier` | string | `low` / `medium` / `high`. |
| `pep_flag` | int | 0/1. |

## `transactions.csv` — ~390,000 rows

| column | type | notes |
|---|---|---|
| `txn_id` | string | Primary key, `TX-000000001`. |
| `customer_id` | string | FK → `customers.customer_id`. |
| `ts` | datetime | `YYYY-MM-DD HH:MM:SS`, spanning ~12 months. |
| `amount_mxn` | decimal | Amount in MXN. |
| `direction` | string | `credit` (money in) / `debit` (money out). |
| `txn_type` | string | `deposit_cash`, `transfer_in`, `transfer_out`, `card_purchase`, `withdrawal_atm`, `payroll`. |
| `channel` | string | `branch`, `spei`, `card`, `atm`. |
| `counterparty_ref` | string | Hashed counterparty token (pseudonymized). |

## `judicial_orders.csv` — 38 rows

| column | type | notes |
|---|---|---|
| `order_id` | string | e.g. `OFICIO-2026-0007`. Note one id ends in `-BIS`. |
| `received_ts` | datetime | When the order arrived. **File row order ≠ chronological order.** |
| `authority` | string | Issuing authority (free text). |
| `channel` | string | How it arrived (email / portal / physical / valija). |
| `order_type_hint` | string | A *rough* hint (`freeze`/`info`/`unfreeze`). **Do not fully trust it** — the truth is in `raw_text_es`. |
| `raw_text_es` | string | **The actual order.** Unstructured Spanish. Contains the subject name(s) and, sometimes, `CURP:` / `RFC:` / entidad (state). Quality varies: some clean, some with typos, missing or malformed IDs, multiple subjects, or too little information. |

---

## What is intentionally messy

The datasets contain realistic imperfections by design. Part of the evaluation is whether you
notice and handle them. A few examples (non-exhaustive): common names shared by several
customers; accent/spelling mismatches between an order and a customer record; malformed or
missing identifiers; one order that references another; a re-sent duplicate; and at least one
subject whose transaction history looks unusual. **Not every order will have a match** — some
name people who are not customers at all (the right answer is to report no relationship), and a
few of those closely resemble a real but *different* customer, so a careless matcher would act on
the wrong person. How you surface, quantify, and decide what to do about all of this is up to you.
