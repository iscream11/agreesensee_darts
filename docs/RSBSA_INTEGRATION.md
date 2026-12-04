# RSBSA Registry Integration

Farmers already enrolled in the RSBSA (Registry System for Basic Sectors in
Agriculture) can look up their record by RSBSA number when they register, and
have their name, contact number, barangay and farm details filled in. Farmers
without an RSBSA number can register too: they get a provisional reference,
which is not an RSBSA number (§8).

**Status: the app side is built, but there's no RSBSA data in the registry
yet.** The lookup works once the MAO's RSBSA data has been imported into
Supabase (steps below). Until then the registration screen says the registry
"is not connected to AgriSense yet" and farmers register manually, as before.

**No real RSBSA records are included anywhere in this repository.** For
development and testing only, it ships 49 *synthetic* records: fictional
people with numbers in the reserved `99-99-99-…` range, which no real RSBSA
number can use. They are labelled as test data everywhere they appear, and
release builds refuse them. See §7.

---

## 1. What is needed from the MAO

| Item | Detail |
|---|---|
| **Data** | The RSBSA enrollment list for Tubungan, exported from the MAO's copy of the RSBSA / DA FFRS records (spreadsheet or CSV). |
| **Fields** | Only the columns in `datasets/rsbsa_registry_template.csv` (see §3). Do **not** send birth dates, IDs, household, income or other enrollment-form data; AgriSense doesn't need them. |
| **Authority** | Written approval from the Municipal Agriculturist to use the list for AgriSense registration. Under the Data Privacy Act of 2012 (RA 10173), this should be a data sharing agreement that names the purpose (registration pre-fill and residency verification), who holds the data, how long it is kept, and how it is deleted. Let the LGU's Data Protection Officer review it. |
| **Refresh** | An agreed schedule (e.g. monthly, or after each RSBSA enrollment drive) for sending an updated export. |
| **Contact** | A named MAO staff member who can confirm disputed records (wrong name, number already in use). |

A direct API connection to the DA's national RSBSA/FFRS system is not used.
No such public API is documented, and access would need DA central office
approval. If the DA ever grants one, only `RsbsaRepository.lookup` (Dart) or
the body of `public.lookup_rsbsa` (SQL) would need to change. The app, the
privacy rules and the duplicate checks stay the same.

## 2. One-time database setup

Run `supabase/migrations/004_rsbsa_registry.sql` in the Supabase SQL Editor.
It creates:

- **`rsbsa_registry`**: the imported records. Row-level security is on and
  every grant to `anon` and `authenticated` is revoked, so the app's public
  key **cannot read the table directly**. This differs on purpose from the
  other AgriSense tables, where RLS is off.
- **`lookup_rsbsa(p_rsbsa)`**: the only way the app can reach the data
  (a `SECURITY DEFINER` function). It:
  - returns at most one record, and only when all 15 digits match exactly
    (no partial, prefix or name search);
  - returns only the fields registration needs;
  - returns **no personal details** if an AgriSense account already uses that
    number, only `already_registered = true`;
  - allows at most 10 lookups per client IP per 15 minutes, to block scripts
    that try number after number.
- **A unique index on `profiles` RSBSA numbers** (compared on digits only).
  This means one AgriSense account per RSBSA number. If existing accounts
  already share a number, the migration stops and lists them. Fix those with
  the MAO, then run it again.

## 3. Importing the MAO export

1. Map the MAO spreadsheet onto `datasets/rsbsa_registry_template.csv`:

   | Column | Required | Notes |
   |---|---|---|
   | `rsbsa_number` | yes | Write it in the dashed form `RR-PP-MM-BBB-SSSSSS`. It must have exactly 15 digits, or the row is rejected. |
   | `first_name`, `last_name` | yes | |
   | `middle_name`, `name_extension` | no | Put Jr./Sr./III in `name_extension`. |
   | `contact_number` | no | |
   | `barangay`, `farm_barangay` | no | Spell them as in the app's barangay list (`AppConstants.barangays`). "Brgy." prefixes and letter case are ignored. Names the app can't match are left blank for the farmer to choose. |
   | `farm_area_ha` | no | Hectares, as a number. |
   | `source_batch` | yes | A label for this import, e.g. `MAO-RSBSA-2026-11`. |

2. In Supabase **Table Editor → rsbsa_registry → Insert → Import data from
   CSV**, upload the file. The dashboard runs as the table owner, so the
   lockdown above does not get in the way.
3. Check: `select count(*), source_batch from rsbsa_registry group by 2;`
4. **Refreshing:** for an updated export, first import it under a new
   `source_batch` label (for example into a staging copy of the table, then
   upsert on `rsbsa_number`). Then delete rows from older batches that are no
   longer in the export:
   `delete from rsbsa_registry where source_batch <> '<new batch>';`
5. Delete the CSV from wherever it was handled once it has been imported. It
   contains personal data and must not be committed to the repository.

## 4. How the app behaves

| Lookup result | What the farmer sees |
|---|---|
| Exact match | The record is shown for review first. "Use these details" fills the form, and every field can still be edited. Missing fields are marked "Not on your RSBSA record — please fill in". |
| No match | "No RSBSA record found", with advice to check the card. They can still register manually. |
| Number already has an account | "This RSBSA number is already registered", with a link to sign in. Registering with that number is blocked. |
| Registry not set up / offline / too many tries | A plain explanation, and they continue manually. |

Every farmer sees a **Review your details** step before the account is
created. Values are tagged *RSBSA* (or *TEST* for a synthetic record),
*Updated* or *Added*. Registry records are held in memory only for the
registration screen and are never saved on the device. A farmer who registers
themselves with an RSBSA number starts as **pending verification**: a matching
number shows that the farmer knows the number, not that they are the farmer,
so a technician still confirms it. The number is optional: a farmer who leaves
it blank gets a provisional reference and stays **unverified** (§8).

Details copied from a record belong to that record's number. If the number is
changed or cleared before the account is created, they are taken out of the
form again, except for fields that were edited in the meantime.

Barangays are copied only when the record's value is on the municipality's
list. A value that is not on the list is quoted under the field ("Your RSBSA
record lists "…", which is not one of this municipality's barangays"), and
the farmer picks the right one. The farm location is copied only from the
record's `farm_barangay`. The farmer's residence is never used in its place.

**Technician interview registration** (Technician portal → Farmers → Register)
uses the same lookup from a search bar, which checks the AgriSense roster
first so an existing account is never registered twice. The farmer's status
is saved from the evidence the technician has:

| Evidence | Saved as |
|---|---|
| The number matched the registry, or the technician ticked that they checked it against the farmer's RSBSA ID / enrollment stub | **Verified**, with the technician as *verified by* and today as *verified on* |
| A number was given but not checked | **Pending** |
| No number | **Unverified**, with a provisional reference (§8) |

Nobody can mark an account verified unless it has an RSBSA number. A provisional
reference does not count as one.

## 5. Known limits

- An RSBSA number cannot be added to an account after registration. No screen
  does this yet, which matters most for farmers who start with a provisional
  reference (§8).
- The rate limit counts lookups per IP address, as reported by the Supabase
  gateway. Farmers who share a mobile carrier's IP address could hit the limit
  together on a very busy day. If that happens, raise `c_limit` in the
  function.
- AgriSense's `profiles` table itself is still readable with the public key
  (RLS off, a project-wide design choice). The RSBSA registry is protected
  separately. Locking down `profiles` would be a separate project-wide change.
  In live mode the app no longer downloads or caches the `password` column,
  but because RLS is off, a client using the public key could still select
  it. Passwords
  are stored in plain text (custom auth), which is a separate project-wide
  gap.

## 6. Where registered farmers appear

The Technician portal and the MAO portal (the `mao` role signs in to
`/admin`) read the same tables: `profiles`, `farms`, `crop_declarations`,
`production_reports` and `bagsakans`. Their totals come from one shared
calculation (`RegistryAudit.summarize` in
`lib/core/logic/registry_audit.dart`, exposed as `registrySummaryProvider`).
The technician dashboard and the MAO overview therefore cannot disagree. The
same calculation lists **record checks**: accounts with no farm, a verified
account with no RSBSA number or no record of who verified it, a declaration
whose farm belongs to someone else, a report filed through a bagsakan with
no hub named, and so on. Missing values are shown as "Not recorded" and are
never filled in.

## 7. Synthetic test data (development and testing only)

These records are **fictional**. They are not MAO or government RSBSA
records and describe no real person. Use them only to test the lookup and
registration flow.

| RSBSA number | Name | What it tests |
|---|---|---|
| `99-99-99-001-000001` | Ana Santos Halimbawa | Complete record (contact, Igpaho, 1.25 ha) |
| `99-99-99-001-000002` | Benjie Pagsubok | No contact number |
| `99-99-99-001-000003` | Carmela Diaz Sampol | No farm area |
| `99-99-99-001-000004` | Dionisio Halimbawa Jr. | Name extension; residence written "Brgy. Zone I"; parcel in Adgao |
| `99-99-99-001-000005` | Erlinda Pagsubok | Barangay not on the municipality's list; no farm barangay |
| `99-99-99-001-000006` | Fernando Sampol | Name only |
| `99-99-99-001-000007` to `-000046` | 40 more farmers | Contact number, barangays and farm area all on file, except where the next table says otherwise |
| `99-99-99-001-000099` | (none) | Deliberately absent, to test "not found" |
| `99-99-99-002-000123` | Luzviminda Halimbawa | Duplicate: the demo account of Juan Dela Cruz has this number |
| `99-99-99-002-200001` | Milagros Pagsubok | Duplicate: seeded member 1 has this number |
| `99-99-99-002-200008` | Rolando Sampol | Duplicate: seeded member 8 has this number |

Differences among `-000007` to `-000046`, by the last two digits:

| What is different | Records |
|---|---|
| No middle name | The odd numbers |
| No contact number | 08, 14, 20, 26, 32, 38, 44 |
| No farm area | 09, 15, 21, 27, 33, 39, 45 |
| Barangay not on the municipality's list | 11 (no farm barangay either), 29 (farm barangay not on the list either) |
| Farm in another barangay than the residence | 17, 35 |
| No farm barangay | 40 |
| No barangay of residence | 42 |
| Name extension | 14 (Sr.), 20 (III), 39 (Jr.) |

The last three rows of the first table test duplicate prevention. Looking up one
of those numbers must answer "already registered" and never show the registry
row. They need the demo accounts, which offline demo mode and
`supabase/seed.sql` both create.

The same 49 records are in `lib/dev/synthetic_rsbsa_registry.dart` (offline) and
`supabase/dev/rsbsa_synthetic_test_data.sql` (Supabase). Change both files
together: `test/rsbsa_lookup_test.dart` fails if they differ.

**Why these numbers can't be mistaken for real ones.** An RSBSA number begins
with PSGC region, province and municipality codes. PSGC regions run from 01 to
19, so `99-99-99` can never be issued. In addition:

- every synthetic registry row has `source_batch = 'SYNTHETIC-TEST-DATA'`, and
  migration 005 adds a constraint so that a `99-99-99` number and that label
  always go together;
- the app labels these records everywhere it shows them: "Synthetic test
  record found", "SYNTHETIC TEST DATA — not an MAO record", review tags
  *TEST*, and stored numbers shown as `… (TEST)` in the Technician and MAO
  portals;
- **release builds refuse `99-99-99` numbers** at lookup and at account
  creation (`Rsbsa.syntheticAllowed` is false when `kReleaseMode`).

The local demo accounts (offline demo mode and `supabase/seed.sql`) also use
the synthetic range, `99-99-99-002-…`, so none of them carries a real-looking
number either. Four of them have no RSBSA number and carry a provisional
reference instead (§8).

### Offline demo mode (no Supabase configured)

Nothing to load. In a debug or profile build, the lookup is answered from
`lib/dev/synthetic_rsbsa_registry.dart`:

- `99-99-99-001-000001` to `-000046` find their record;
- a synthetic number that a local account already uses gets "already
  registered", the same as the live function;
- any other `99-99-99` number gets "No RSBSA record found";
- a number outside that range gets "not connected in offline demo mode".

While a number is being typed, both registration forms drop down the test
numbers that start with it and are not registered yet. This is for offline demo
mode only. The MAO registry is never listed, so that nobody can browse other
farmers' numbers.

### Development Supabase project

1. Set up the database: `supabase/schema.sql`, `supabase/seed.sql`, then
   migrations 004 and 005. A database created before provisional references
   also needs 006 (§8).
2. Open `supabase/dev/rsbsa_synthetic_test_data.sql` in the SQL Editor.
   Delete the two dashes in front of
   `set agrisense.allow_synthetic_rsbsa = 'on';` and run it. Without that
   line it stops without changing anything. It also refuses to run if the
   registry already holds any real (non-synthetic) row, so it cannot be mixed
   into a production registry.
3. Test with a **debug** build (`flutter run`). A release build will refuse
   the numbers.
4. Remember the throttle: 10 lookups per IP per 15 minutes. Offline demo mode
   has no throttle, so use it to go through many records at once.

### Removing it

Run `supabase/dev/rsbsa_synthetic_test_data_remove.sql`. It deletes only
registry rows in the `99-99-99` range or the `SYNTHETIC-TEST-DATA` batch, and
confirms that none are left. It deletes no account. It then **lists** the
accounts holding a synthetic number and where each one came from:

- `registered in testing`: made while trying the lookup (`99-99-99-001-…`);
- `seeded demo account`: the fictional accounts of `seed.sql`
  (`99-99-99-002-…`).

To delete the accounts registered in testing as well, uncomment the final
`delete` in that script. It matches `99-99-99-001-…` numbers only and also
leaves the seeded accounts out by id, so the demo members always stay. Deleting
an account also deletes its farms, declarations and reports through
`ON DELETE CASCADE`.

Accounts with a provisional reference are neither listed nor deleted. Nothing in
the data tells a test account from a real farmer without an RSBSA number, so
delete those you made in testing by hand.

## 8. Provisional references (farmers without an RSBSA number)

A farmer who registers without an RSBSA number gets a provisional reference:
`PROV-` and six digits, for example `PROV-000005`. The farmer and the staff can
quote it until the Municipal Agriculture Office enrols the farmer in the RSBSA.

**It is not an RSBSA number.** The app shows it as "Provisional reference — not
an RSBSA number" and never checks or formats it as one, and `lookup_rsbsa` never
reads it. The account stays unverified, and nobody can mark it verified.

- **Where it is shown:** in the message after registration, on the farmer's
  Account tab, and in the Technician and MAO portals. The farmer search in each
  portal accepts it.
- **Who gets one:** farmers. Staff and cooperative accounts do not.
- **Where it comes from:** in Supabase, a trigger on `profiles` takes it from the
  sequence `provisional_reference_seq`. The app does not send one, and a value
  sent by any client is replaced. In offline demo mode it comes from a counter on
  the device, so it is unique on that device only.
- **What the database enforces** on `profiles.provisional_reference`: it is
  unique, it matches `^PROV-[0-9]{6}$`, and it is empty whenever the account has
  an RSBSA number. Once issued it does not change, and it is never issued again
  to someone else. Gaps between references are normal.

### Setting it up

`supabase/schema.sql` includes it for a new database. On an existing one, run
`supabase/migrations/006_provisional_reference.sql` **before** anyone uses this
version of the app. The app reads the new column, so until the migration has been
run, signing in stops with a message that names the file.

Farmers who registered without a number before the migration are left as they
are. To give them references too, run the optional statement at the end of the
migration file once.

### Not built yet

**The app cannot record an RSBSA number on an account that was registered
without one.** The database and the `Profile` model already clear the provisional
reference when a number is recorded, but no screen or action records it. Until
one is added, a farmer who is enrolled later keeps the provisional reference and
stays unverified.
