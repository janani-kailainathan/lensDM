# Astrology & Matching

How lensDM turns birth details into charts and compares two people. Code lives
in `internal/astrology/` (charts) and `internal/matching/` (engines, API,
storage). The README has the endpoint quick start; this file explains the
design.

## In one paragraph

A user saves their birth details once. The server converts the local birth
time to UTC and computes four profiles: a Vakya chart, a Thirukanitham
chart, a Western chart and a numerology profile. All four are stored as JSONB
next to the raw details. A match request loads both users' stored profiles
and runs the requester's chosen engines in parallel. Each engine returns its
own result block. Scores from different systems are **never** combined. A
full chart set takes about 71 µs to compute. Evaluating all four engines
takes about 36 µs.

## Flow

```text
PUT /users/{id}/birth-details
  full_name, gender, birth_date, birth_time, timezone, lat, lon[, utc_offset]
        │
        ▼
  astrology.Compute ── local time → UTC (embedded IANA tzdata) + Local Mean Time
        ├── vakya.Engine         → VedicChart (VAKYA)
        ├── ephem + Lahiri       → VedicChart (THIRUKANITHAM)
        ├── ephem + Placidus     → WesternChart
        └── numerology.Compute   → NumerologyProfile
        │
        ▼
  birth_profiles row: raw details + 4 JSONB charts + chart_versions
                      + indexed filter columns

POST /matches/evaluate {requester_id, target_id[, engines]}
        │
        ▼
  Orchestrator ── requester's preferences (engines, dealbreakers, numerology system)
        ├── load both profiles (stale chart versions are recomputed from raw details)
        ├── cache key = hash(engine versions, options, both chart versions)
        ├── cached? → return stored report (cached: true)
        └── run engines concurrently (errgroup) → MatchReport → match_requests
```

## Birth time and place

- **Raw details are the source of truth.** Charts are a cache and can always
  be recomputed from them.
- **Time zones:** an IANA name (e.g. `Asia/Colombo`) is resolved with the Go
  `time/tzdata` package embedded in the binary, including historical rules:
  - Sri Lanka: `+06:30` from 1996-05-25, `+06:00` from 1996-10-26, back to
    `+05:30` on 2006-04-15
  - India: wartime `+06:30` in 1942–45, Madras time `+05:21:10` before 1906
- **Problem times:**
  - A time inside a skipped hour is rejected (`422`).
  - A time that occurred twice uses the earlier instant (`ambiguous: true`),
    unless `utc_offset` picks the other one.
- **Local Mean Time** at the birth longitude is reported alongside UTC.

## Ephemeris

| Use | Source | Licence |
| --- | --- | --- |
| Thirukanitham, Western | Astronomy Engine v2.1.19 (`astronomy.c`), vendored in `internal/astrology/ephem`, called via Cgo | MIT |
| Sidereal time, obliquity, nutation, Ascendant, MC, Placidus, Lahiri | Pure Go in `internal/astrology/sky` (Meeus, IAU formulas) | ours |
| Vakya | Pure Go Surya Siddhanta in `internal/astrology/vakya` | ours |

- Astronomy Engine is accurate to about ±1′. It keeps process-global state,
  so every call is serialised by one mutex. A whole chart is a single C call.
- **Lahiri ayanamsa:** 23°15′00.658″ at 1956-03-21, less nutation, advanced
  by IAU 1976 precession. This is the Indian Astronomical Ephemeris
  definition.
- **Positions:** apparent longitude − nutation − ayanamsa. Rahu is the mean
  lunar node.
- **Swiss Ephemeris is not used** in the product, because of its AGPL
  licence. See *Testing* for its one role, as an external reference.

## The charts

### Vedic chart (shared by both Vedic systems)

- **Positions:** Lagna and nine grahas (Sun, Moon, Mars, Mercury, Jupiter,
  Venus, Saturn, Rahu, Ketu).
- **For each:** rasi, degree within the rasi, nakshatra, pada, navamsa (D9),
  and whole-sign house from the Lagna.
- **Exact boundaries:** these divisions use integer milli-arcseconds, so
  boundaries such as 30° are exact.
- **Moon:** the Moon sign and janma nakshatra are surfaced at the top level.
- **Dosha:** included (see *Rules*).

### VEDIC_VAKYA — Surya Siddhanta + Chandravakya

- **Ahargana:** days counted from the Kali Yuga epoch, mean midnight at
  Ujjain, 18 February 3102 BCE.
- **Mean motions:** Surya Siddhanta revolution numbers per mahayuga (planets)
  and per kalpa (apsides), computed in exact integer arithmetic.
- **Planets:** Manda (equation of centre) and Sighra (equation of
  conjunction) corrections, in the four-step Surya Siddhanta order. The
  epicycles vary between their odd- and even-quadrant values.
- **Moon:** Vararuchi's Chandravakya method. A 248-day cycle (9 anomalistic
  months) of daily vakyas, interpolated with a 4-point Lagrange polynomial.
  The vakyas are regenerated from Surya Siddhanta constants and rounded to
  the arcminute.
- **Lagna:** the sayana Ascendant less the Surya Siddhanta trepidation
  ayanamsa (±27°, zero in 499 CE).
- **Bija** (`vakya_bija.csv`): drift slopes in arcminutes per century since
  the Kali epoch. They are added to raw positions of Jupiter, Saturn, Rahu
  (Ketu follows), Mercury and Venus. **All 0 until calibrated.**
- **Overrides** (`vakya_overrides.csv`):
  - `vakya` rows pin individual Chandravakyas to printed values.
  - `shift` rows add date-range corrections per body (dates in IST).
- **Versioning:** editing either CSV changes the engine version, so stored
  charts are recomputed.

Accuracy against a modern sky, 1950–2040:
- **Sun:** within 0.7°.
- **Moon:** within 3.9°; its nakshatra agrees about 92% of the time.
- **Jupiter, Saturn, Rahu:** 4–6° off. That is the known Surya Siddhanta
  drift, which bija calibration exists to correct.

### VEDIC_THIRUKANITHAM

- Astronomy Engine positions, Lahiri ayanamsa, mean node.
- Produces the same `VedicChart` shape and uses the same rules as Vakya.

### WESTERN_SYNASTRY

- Tropical apparent positions, Sun to Pluto.
- Ascendant, Midheaven and Placidus cusps. Porphyry is used beyond the polar
  circles, where Placidus is undefined.
- Each body's sign and house.

### NUMEROLOGY

- **Letter tables:** Pythagorean and Chaldean, both computed.
- **Name:** only A–Z letters count. Common accents are folded; other scripts
  are ignored, and a name with no Latin letters is rejected.
- **Numbers:** Life Path, Birth Number, Destiny (Expression) and Soul Urge.
- **Master numbers:** Pythagorean keeps 11, 22 and 33; Chaldean always
  reduces to 1–9.

## Matching engines

All engines implement one interface and register in one place:

```go
type Matcher interface {
    ID() EngineID
    Version() string // part of the report cache key
    Evaluate(ctx context.Context, requester, target UserProfile, opts MatchOptions) (EngineResult, error)
}
```

To add an engine, implement `Matcher` and register it in
`matching.DefaultRegistry`. Nothing else changes. A failing or panicking
engine yields an `ERROR` block; the other engines are unaffected.

| Engine | Score | Verdict |
| --- | --- | --- |
| `VEDIC_VAKYA`, `VEDIC_THIRUKANITHAM` | porutham points / 10 | See *Vedic verdict* |
| `WESTERN_SYNASTRY` | 0–100 | ≥ 65 RECOMMENDED, ≥ 45 ACCEPTABLE |
| `NUMEROLOGY` | 0–100 (requester's system; the other system is shown too) | ≥ 75 RECOMMENDED, ≥ 55 ACCEPTABLE |

- **Vedic engines** need one female and one male profile, because porutham
  counts from the bride's star. Other pairs get `UNSUPPORTED`.
- **Synastry** finds aspects between both users' Sun, Moon, Mercury, Venus
  and Mars:

  | Aspect | Orb | Tone |
  | --- | --- | --- |
  | Conjunction | 8° | +0.75 |
  | Sextile | 5° | +0.75 |
  | Square | 7° | −1 |
  | Trine | 8° | +1 |
  | Opposition | 8° | −0.5 |

  - Each aspect's effect is pair weight × tone × closeness. Sun–Moon and
    Venus–Mars weigh 3.
  - Effects are summed, and the score is 50 + 50·tanh(sum/6).
- **Numerology harmony:** numbers in the same concord triad (1-5-7, 2-4-8,
  3-6-9) score 1.0, others 0.5. Weights: Life Path 0.4, Destiny 0.25, Soul
  Urge 0.25, Birth Number 0.1.

The synastry and numerology scales are heuristics. They rank pairs
consistently, but they are not probabilities.

### Vedic verdict

1. **NOT_RECOMMENDED** if Rajju fails, Vedhai fails, or (when
   `require_sevvai_compatible`, default on) the Sevvai doshas mismatch.
2. Otherwise **CONSULT_ASTROLOGER** if Rajju is `CONSULT_ASTROLOGER`.
3. Otherwise **RECOMMENDED** at ≥ 7 points, **ACCEPTABLE** at ≥ 5, else
   NOT_RECOMMENDED.

### Dealbreakers (per requester)

`require_rajju_match`, `require_vedhai_match`, `require_papa_samyam`,
`min_poruthams` and `require_sevvai_compatible` (default **true**). Every
failure is listed as `ENGINE: rule` in the report's `blocked_by`.

## Rules (`vedic.RuleConfig`, default `TAMIL_SRI_LANKA_2`)

Every regional convention lives in one struct with validation, so other
regions can get their own ruleset without code changes. The ruleset is part
of the cache key. Counts run from the bride to the groom.

| Rule | Tamil / Sri Lankan default |
| --- | --- |
| Rasi | 7, 9, 10, 11, 12 pass (1.0). 2–6 earn 0.5 if Rasi Adhipathi is not an enemy pairing. 8 (ashtama) fails. |
| Same rasi (count 1) | Groom's star ahead: 1.0. Behind: 0.5. Same star: the eka nakshatra grade. |
| Eka nakshatra (Dina) | Pass: Rohini, Thiruvathirai, Magam, Hastham, Visakam, Thiruvonam, Uthirattathi, Revathi. Fail: Bharani, Ayilyam, Swathi, Kettai, Moolam, Avittam, Sathayam. Others 0.5. |
| Rajju exception | Same star on the pass list with different padas: exempt (`PASS_EKA_NAKSHATRA_EXCEPTION`). Same pada: `CONSULT_ASTROLOGER`. |
| Papa Samyam | Mars 1, Rahu/Ketu/Saturn 0.75, Sun 0.5 in houses 1, 2, 4, 7, 8, 12 from Lagna ×1, Moon ×0.5, Venus ×0.5. Balanced if 0 ≤ groom − bride ≤ 1.5, or within ±1.0. |
| Sevvai | Mars in 2, 4, 7, 8, 12 from Lagna, Moon or Venus. See *Sevvai cancellation*. |
| Rahu-Ketu | Rahu or Ketu in 1, 2, 7, 8 from Lagna. |

**Sevvai cancellation.** The dosha is cancelled by any of:
- Mars in Mesha, Vrischika or Makara.
- A house-sign exception for every reference that flagged it:
  - 2nd house in Mithuna or Kanni
  - 4th house in Mesha or Vrischika
  - 7th house in Kataka or Makara
  - 8th house in Dhanus or Meena
  - 12th house in Rishabha or Thula
- Jupiter conjunct Mars, or aspecting it (5th, 7th, 9th).

If both partners have an active Sevvai dosha, it cancels for the match.

The remaining porutham tables (Dina, Gana, Mahendra, Stree Deergha, Yoni,
Vasya, Rajju groups, Vedhai pairs, planetary friendships) follow the common
Tamil convention.

## Storage and caching

| Table | Holds |
| --- | --- |
| `birth_profiles` | Raw birth details, the resolved birth instant, 4 JSONB charts, `chart_versions`, and indexed filters: `vakya_nakshatra`, `thiru_nakshatra`, `vakya_dosha`, `thiru_dosha`, `western_sun`, `life_path` |
| `match_preferences` | Preferred engines, dealbreakers, numerology system |
| `match_requests` | Every report, unique on `(requester_id, target_id, engine_versions_hash)` |

- **Chart versions** (current: Vakya `ss3-…`, Thirukanitham
  `lahiri-ae2.1.19-3`, Western `placidus-ae2.1.19-2`, Numerology `1`).
  Whenever an algorithm changes, its version is bumped. Charts stored under
  an older version are recomputed from the raw details the next time they
  are loaded.
- **Report cache key:** engine versions, options (including the ruleset) and
  both users' chart versions. Changing any of them produces a fresh report;
  otherwise the stored one is returned with `cached: true`.

## API

| Method | Path | Purpose |
| --- | --- | --- |
| PUT / GET | `/api/v1/users/{userID}/birth-details` | Save details and compute charts / read them |
| PUT / GET | `/api/v1/users/{userID}/match-preferences` | Engines, dealbreakers, numerology system |
| GET | `/api/v1/matches/engines` | Registered engines and versions |
| POST | `/api/v1/matches/evaluate` | Run a match |

Full schemas are in `docs/openapi.yaml`, browsable at `/docs` in dev builds.

## Testing

**How we test it:** table-driven unit tests for every engine and rule, run
with `go test -race`. Positions are checked against published reference
values: Meeus examples, Burgess's Surya Siddhanta tables and the traditional
Chandravakyas. Integration tests run against Postgres. The modern ephemeris
was cross-checked once against Swiss Ephemeris, used only as an external
reference.

```bash
go test -race ./internal/astrology/... ./internal/matching/...   # unit tests
TEST_DATABASE_URL='postgres://lensdm:lensdm@localhost:5432/lensdm?sslmode=disable' \
  go test -race -count=1 ./internal/matching/...                 # + Postgres integration
go test -run '^$' -bench . ./internal/matching/ ./internal/astrology/   # speed
```

| Area | What is checked |
| --- | --- |
| `sky`, `ephem` | Meeus reference values: sidereal time, Lahiri, Moon and Venus to within 1′. Ascendant on the eastern horizon for latitudes up to ±80°. Placidus geometry. 32 goroutines produce identical results (C library mutex). |
| `vakya` | Kali-epoch state. Apsides against Burgess's 499 CE table. Chandravakyas 1, 2 and 248. Mesha sankranti on 13 or 14 April for 1950–2040. Bounds against modern Lahiri. Bija and overrides. Reference-chart parsing. Synthetic round trip where the fitter recovers known bija. |
| `vedic` | Table integrity, boundaries, every rule above with hand-worked values, `RuleConfig` validation. |
| `astrology` | Sri Lanka and India time-zone edge cases, Local Mean Time, full chart computation, 24 goroutines computing concurrently. |
| `numerology`, `western` | Hand-checked numbers including master numbers. Synastry orbs and symmetry. |
| `matching` | All engines table-driven. Preferences, dealbreakers and defaults. Cache, plus failing and panicking engines. 400 concurrent requests. Evaluation under 1 ms. Postgres round trip and stale-chart recomputation. |
| `cmd/api` | Docs sync: every route and JSON field matches `openapi.yaml`. |

**Swiss Ephemeris cross-check (one-off, local).** Swiss Ephemeris is AGPL. It
is used only as a local, external test reference and is not linked into,
distributed with, or run by lensDM. pyswisseph 2.10.03, in Moshier mode, was
compared over 600 births from 1900 to 2050 at 12 locations:

| Quantity | Mean / max difference |
| --- | --- |
| Lahiri ayanamsa | 0.12″ / 0.29″ |
| Grahas, Sun–Pluto | 0.5–9″ / up to 19″ |
| Mean node (Rahu/Ketu) | 0.13″ / 0.19″ |
| Lagna, Ascendant, MC, Placidus cusps | under 0.2″ / 2.2″ |
| Rasi / nakshatra / sign / house changes | none |
| Pada / navamsa changes | 1 of 6000 (a point 1″ past a pada boundary) |

It found one bug, since fixed: above the polar circles the Ascendant could
land on the western horizon. Swiss Ephemeris has no Vakya mode, so Vakya is
checked only against reference charts.

**Vakya reference charts.** `testdata/vakya_reference.csv` takes one real
chart per row; it is empty, so `TestReferenceCharts` is skipped for now. Once
charts are added, run `go run ./cmd/vakyafit`. It lists every mismatch and
suggests `vakya_bija.csv` slopes. The test then fails on any real mismatch.

## Open items

- **Vakya calibration:** add 15–20 real Vakya charts, fit the bija and
  verify.
- **Possible options:** true node, other ayanamsas (KP, Raman) and other
  house systems. Each would be implemented from published definitions, not
  from Swiss Ephemeris code.
- **Authentication:** birth details are sensitive personal data and need it
  before launch.
