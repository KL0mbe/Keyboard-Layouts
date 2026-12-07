# Keyboard Character Lookup

A lookup tool that maps key combinations to the characters they produce across keyboard layouts and platforms. Ask "what does `Option` + `e` produce on a Danish Mac layout?" or "which keys produce `ô` here?" and get an answer grounded in the layout data the OS actually ships.

## Why this exists

"What character does this key produce?" sounds trivial but isn't. The answer depends on the platform (macOS, Windows and Linux), the physical form factor (ANSI, ISO, JIS), the letter layout (qwerty, azerty, qwertz, fgğıod,...), the active modifier layers (shift, command, shift+option,...), and dead-key primed state. Vendor layout data is inconsistent, sparsely documented, and encoded differently on every platform. This project models that complexity in a normalized database and builds the ingest pipeline that gets real OS layout data into it.

## Tech stack

- **Database:** PostgreSQL: 12-table normalized schema
- **Data pipeline:** Python: Apple `.keylayout` XML parser
- **Layout extraction:** [macXtract](https://github.com/KL0mbe/macxtract): My own C tool that decompiles macOS's compiled keyboard layouts into `.keylayout` XML files
- **Backend / API:** Go
- **Frontend:** React + TypeScript, lives at [klombe.com/keyboards](https://klombe.com/keyboards), [Source](https://github.com/KL0mbe/KL0mbe.github.io)
- **Deployment:** Docker Compose, self hosted behind a Cloudflare Tunnel (running the stack locally does not require Cloudflare tunnel)

## How it works

### Schema

Twelve tables, normalized to 3NF (minimum), each fact lives in one place instead of being duplicated across rows:

- **Hardware specific keys are flagged per key code, not per combo.** Each key code in `physical_keys` can point to a `key_groups` entry: `iso` (the ISO-only key next to 1), `iso_relocate` (the key that moves between ANSI and ISO), `jis` (JIS-only keys), `numpad` and `legacy` (codes from keyboards Apple no longer makes). Every other key exists on every keyboard and needs no flag.
- **Variants** are distinguished by a variant number plus a `layout_id` column, instead of baking letter-layout into the identifier. Determined by reading key codes 12-17 in the order (12, 13, 14, 15, 17, 16) as those represent the "qwerty" row.
- **Dead Keys** are modeled as `compositions` and not `key_combos`, instead the outputs that involve dead keys are. Using ordered `composition_steps`, each pointing to an existing row in `key_combos`. A dead key press like `Shift + ¨` is stored once and reused as the first step of every composition it starts (Ä, ö, ë, ...). Chained dead keys are simply more steps.
- Derived and redundant columns were identified and removed during normalization.

### The KLO identifier

Every layout gets a stable identifier that bridges the gap between Windows KLID identifiers and Apple's `com.apple.keylayout.X` names. It's called the KLO Keyboard Layout Code (the O is the "o" in code, since KLC sounded too much like KFC) and takes the form `platform-lang-COUNTRY-variant`, e.g. `m-en-US-2`. Variant `0` is inferred when none is given. It encodes only immutable physical facts about a layout — notably, the ANSI/ISO standard is **not** part of the string. That distinction lives per key code in the schema, since `.keylayout` files are standard agnostic and rely solely on keycodes, so one identifier maps to one layout regardless of form factor.

KLOs are assigned through a registry, `parser/scripts/kloRegistry.csv`, which maps each layout's source id (Apple's `com.apple.keylayout.X`, Windows KLID) to its KLO. The parser reuses a registered KLO as is. A layout not yet in the registry gets the next free variant number for its `lang-COUNTRY` and is added. Rows are never deleted, so a retired layout's KLO is never reused. Variant `0` (no suffix) goes to the layout most commonly used on that platform in that country at the time of the original seed.

**The registry is subject to change until the first release.**  
From then on it is frozen: existing KLOs never change, and new layouts are only ever appended.

### Data pipeline (macOS)

Real layout data is messy, so most of the work is ingest:

1. Extract every layout installed on macOS with macXtract. Each file is named by its official Apple ID (`com.apple.keylayout.X`) from the TIS registry, so layout identity needs no matching.
2. Skip excluded layouts and strip control character references the XML parser can't read.
3. Parse each `.keylayout` into key-combo → character mappings, resolving which modifier layer each combination selects.
4. Resolve each layout's dead key state (\<actions>, \<when state=...>, \<terminators>) into ordered multi step sequences, including chained dead key compositions. Every key press that triggers a step's action, and every action that leads into a dead key state, becomes its own composition. Only silent steps are included in compositions, that means that a key that types something and then enters a state is not included in compositions as it is not a dead key.
5. Resolve each layout's language/country and native name, then assemble the KLO and the database rows in csv files.

## Queries

v2 (macOS Beta) supports the core lookup end to end:

- **Character-name lookup**: given a character and country, return every way to produce it on that country's layouts, both single combos(shift+q -> Q) as well as multi stage dead key compositions(option+¨, then shift + A -> Ã).

## Setup

The stack runs in Docker: a Postgres container (schema and seed applied automatically on first startup) and the Go API container.

### Prerequisites

- Docker and Docker Compose

### Configuration

Copy the `.env.example` into a `.env` file and fill in your own username and password for the Postgres db.

```bash
POSTGRES_USER=username
POSTGRES_PASSWORD=password
```

### Run

```bash
docker compose up -d --build
```

On first start, Postgres runs the schema and seeds automatically from `db/` and `logs/` populating the database into a `pgdata` volume. The API is then available on port 8080.

To wipe and reseed from scratch including the data volume:

```bash
docker compose down -v && docker compose up -d --build
```
The seed checks itself: after each insert it compares the number of staged rows with the number inserted, and aborts with an error if any row was dropped.

### API usage

**All responses are application/json. Both endpoints are GET-only.**

Two GET endpoints are exposed at `api.klombe.com` (`http://localhost:8080` when running locally).

**1. List countries** returns every country's English name, native name and iso_3166 code.

    GET /countries

Example:
`curl 'https://api.klombe.com/countries'`

Response:

```json
[
    {
        "country": "Hungary",
        "id": 2,
        "iso_3166": "HU",
        "native_name": "Magyarország"
    },
    {
        "country": "Canada",
        "id": 5,
        "iso_3166": "CA",
        "native_name": "ᑲᓇᑕᒥ"
    },
    {
        "country": "Canada",
        "id": 6,
        "iso_3166": "CA",
        "native_name": "Canada"
    },...
]
```

The `native_name` is what endpoint 2 expects as the `country` param.

**2. Lookup combos** given `char`(the character to produce) and `country`(the native name from `/countries`), returns all ways to produce that character on that country's layouts, including multi step dead-key compositions.

    GET /?char=<character>&country=<native_name>

Params must be URL encoded for certain characters, such as `&`, `#`, `+`, `%`. Best to stick to the URL standard and percent encode all non ASCII characters.

Example:\
`&` -> `%26`\
`curl 'https://api.klombe.com/?char=%26&country=Danmark'`

Response:

```json
{
  "single": [
    {
      "character": "n",
      "display_name": "Dansk",
      "id": 64,
      "key_code": 45,
      "modify_altgr": false,
      "modify_ctrl": false,
      "modify_caps": false,
      "modify_opt_alt": true,
      "modify_shift": false
    }
  ],
  "compositions": [
    {
      "base_char": "¨",
      "composition_id": 7167,
      "display_name": "Dansk",
      "key_code": 30,
      "layout_id": 64,
      "modify_opt_alt": true,
      "modify_shift": false,
      "modify_caps": false,
      "output_char": "ñ",
      "step": 1
    },
    {
      "base_char": "n",
      "composition_id": 7167,
      "display_name": "Dansk",
      "key_code": 45,
      "layout_id": 64,
      "modify_opt_alt": false,
      "modify_shift": false,
      "modify_caps": false,
      "output_char": "ñ",
      "step": 2
    }
  ]
}
```

- `single` lists key combos that produce the character in one press.
- `compositions` lists multi step dead key sequences. Entries are ordered by `composition_id`, then `step`; group them by `composition_id` to reconstruct each recipe. The example above is one composition: press `Option + ¨` (step 1), then press `n` (step 2) to get `ñ`.
- `display_name` is the layout's human readable name, `layout_id` or `id` is its numeric key from the Postgres database.
- `key_code` is the macOS virtual key code of the key to press. It is always present.
- `character` (single) and `base_char` (compositions) are what that key types with no modifiers, shown as the key's label. They are `null` for keys with no character on their base layer.
- `modify_caps` means Caps Lock must be on. Caps combos that give the same result as a combo without Caps Lock (or with Shift instead of it) are left out.
- A composition with a Caps Lock step is left out when the same layout has a composition for that character without one.
- Keys on the numeric keypad, JIS-only keys and legacy keys are left out of the results, and so is any composition that uses one.

**Errors**:

- Missing params returns 400 Bad Request with plain text message `Missing Parameters: char`.
- DB failure returns 500 Internal Server Error with plain text message e.g. `Countries Query failed`.
- Unknown `country` or a `char` with no matches returns 200 OK with empty arrays `{"single":[], "compositions":[]}`

### Regenerating layout data

The source layouts in `parser/macLayouts` are committed. They were extracted with macXtract v1.0.0 on macOS Sonoma 14.6.1 (`macxtract -o parser/macLayouts`) and verified against `UCKeyTranslate`: 239 of 239 layouts match macOS's own output for every key and modifier combination. Regenerating them requires a Mac (the parser runs anywhere).

The CSVs in `logs/` are committed and up to date. No need to run the parser to produce them. To regenerate them from source `.keylayout` files:

```bash
pip install babel pycountry
cd parser/scripts
python3 -m macParser.keylayoutParser
```

## Status & scope

**v2 (current):** every built in macOS layout (213 after exclusions), shift, option and caps lock modifier layers, dead key compositions and the query above.

### Where the data deliberately differs from the layout files

The database stores what the `.keylayout` files say, with these exceptions:

- **Control characters are stripped.** Keys that only send a control code (tab, return, arrows, escape) have no output, since they don't type a character.
- **Command and control layers aren't parsed.** The layouts define outputs for them, but text fields don't insert characters typed with command or control. 
- **Right side modifiers aren't distinguished.** Many layouts have separate rules for right side modifiers; right shift, right option and right control, but these date from old ADB keyboards. No current apple keyboard (USB or Bluetooth) reports the two sides separately, so those rules never apply.
- **Input-method layouts are excluded.** Chinese, Korean, Japanese kana, Tamil, transliteration and Unicode Hex Input layouts are only the first stage of an input method, so the file alone doesn't say what the user ends up typing, as such they aren't included.
- **Only one keyboard type is parsed per layout.** A layout file can give different keyboard types their own key mappings. The parser reads the one modern ANSI and ISO keyboards use on almost every layout; JIS mappings, and the ANSI or ISO mapping on 8 layouts where the two differ, aren't parsed yet.
- **Numpad and legacy keys are stored but hidden.** The database has them like the files do; the API leaves them out of results.

Deliberately deferred to v3:

- Windows (MSKLC / KLC) layout track
- Linux layout track

Scope was drawn to ship something working over something complete.
