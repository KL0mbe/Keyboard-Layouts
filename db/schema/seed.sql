
BEGIN;

TRUNCATE countries, languages, characters, letter_layouts, key_dependencies, layout_status, platforms, standard_keys, keyboard_layouts, key_combos, compositions, composition_steps RESTART IDENTITY CASCADE;


\set content `cat "/seed/constants.json"`

INSERT INTO platforms (name)
SELECT * FROM jsonb_array_elements_text(:'content'::jsonb -> 'platforms');

INSERT INTO letter_layouts (name)
SELECT * FROM jsonb_object_keys(:'content'::jsonb -> 'letter_layouts');

INSERT INTO layout_status (status)
SELECT * FROM jsonb_array_elements_text(:'content'::jsonb -> 'layout_status');

INSERT INTO key_dependencies (enum)
SELECT * FROM jsonb_array_elements_text(:'content'::jsonb -> 'key_dependencies');

INSERT INTO countries(country, native_name, iso_3166)
VALUES('X','X','X');


CREATE TEMP TABLE IF NOT EXISTS key_code_staging(
platform TEXT NOT NULL,
key_code INTEGER NOT NULL,
enum TEXT
) ON COMMIT DROP;

COPY key_code_staging(platform, key_code, enum) FROM '/seed/logs/standardKeys.csv' WITH (FORMAT csv, HEADER true);


INSERT INTO standard_keys (platform_id, key_code, enum_id)
SELECT p.id, kstage.key_code, keydep.id
FROM key_code_staging AS kstage
JOIN platforms AS p ON p.name = kstage.platform
LEFT JOIN key_dependencies AS keydep ON keydep.enum = kstage.enum;


COPY countries(country, native_name, iso_3166) FROM '/seed/logs/countries.csv' WITH (FORMAT csv, HEADER true);

COPY languages (name, native_name, iso_639) FROM '/seed/logs/languages.csv' WITH (FORMAT csv, HEADER true);

COPY characters (character, unicode_code, unicode_name) FROM '/seed/logs/characters.csv' WITH (FORMAT csv, HEADER true);


CREATE TEMP TABLE IF NOT EXISTS keyboard_staging(
platform TEXT NOT NULL,
language TEXT NOT NULL,
country TEXT NOT NULL,
layout TEXT NOT NULL,
status TEXT NOT NULL,
english_name TEXT NOT NULL,
native_name TEXT NOT NULL,
klo TEXT NOT NULL UNIQUE,
klid TEXT UNIQUE,
apple_id TEXT UNIQUE
) ON COMMIT DROP;

COPY keyboard_staging FROM '/seed/logs/layouts.csv' WITH (FORMAT csv, HEADER true);

INSERT INTO keyboard_layouts (platform_id, language_id, country_id, layout_id, status_id, english_name, native_name, klo, klid, apple_id)
SELECT p.id, lang.id, c.id, lay.id, st.id, staging.english_name, staging.native_name, staging.klo, staging.klid, staging.apple_id
FROM keyboard_staging AS staging
JOIN platforms AS p ON p.name = staging.platform
JOIN languages AS lang ON lang.iso_639 = staging.language
JOIN countries AS c ON c.native_name = staging.country
JOIN letter_layouts AS lay ON lay.name = staging.layout
JOIN layout_status AS st ON st.status = staging.status;

DO $KATHI$
DECLARE staged int; inserted int;
BEGIN
    SELECT count(*) INTO staged FROM keyboard_staging;
    SELECT count(*) INTO inserted FROM keyboard_layouts;
    IF staged <> inserted THEN
        RAISE EXCEPTION 'keyboard_layouts: % staged, % inserted', staged, inserted;
    END IF;
END $KATHI$;

CREATE TEMP TABLE IF NOT EXISTS combos_staging(
output_char TEXT,
key_code INTEGER NOT NULL,
apple_id TEXT NOT NULL,
opt_alt BOOL NOT NULL,
shift BOOL NOT NULL,
caps BOOL NOT NULL,
ctrl BOOL NOT NULL,
altgr BOOL NOT NULL
) ON COMMIT DROP;

COPY combos_staging FROM '/seed/logs/combos.csv' WITH (FORMAT csv, HEADER true);

INSERT INTO key_combos (output_char_id, key_code_id, keyboard_id, modify_opt_alt, modify_shift, modify_caps, modify_ctrl, modify_altgr)
SELECT char.id, skey.id, keyboard.id, cs.opt_alt, cs.shift, cs.caps, cs.ctrl, cs.altgr
FROM combos_staging AS cs
LEFT JOIN characters AS char ON char.character = cs.output_char
JOIN standard_keys AS skey ON skey.key_code = cs.key_code
JOIN keyboard_layouts AS keyboard ON keyboard.apple_id = cs.apple_id
    AND skey.platform_id = keyboard.platform_id
WHERE (cs.output_char IS NULL OR char.id IS NOT NULL);

DO $KATHI$
DECLARE staged int; inserted int;
BEGIN
    SELECT count(*) INTO staged FROM combos_staging;
    SELECT count(*) INTO inserted FROM key_combos;
    IF staged <> inserted THEN
        RAISE EXCEPTION 'key_combos: % staged, % inserted', staged, inserted;
    END IF;
END $KATHI$;

CREATE TEMP TABLE IF NOT EXISTS composition_staging(
output_char TEXT NOT NULL,
apple_id TEXT NOT NULL,
steps JSONB NOT NULL
) ON COMMIT DROP;

COPY composition_staging FROM '/seed/logs/compositions.csv' WITH (FORMAT csv, HEADER true);

WITH rows AS (
SELECT *, row_number() OVER (ORDER BY ctid) AS rn
FROM composition_staging
), ins AS (
INSERT INTO compositions (output_char_id, keyboard_id)
SELECT out.id, layout.id
FROM rows
JOIN characters AS out ON out.character = rows.output_char
JOIN keyboard_layouts AS layout ON layout.apple_id = rows.apple_id
ORDER BY rows.rn
RETURNING id
), paired AS (
SELECT id AS composition_id, row_number() OVER (ORDER BY id) AS rn
FROM ins
) INSERT INTO composition_steps(step, composition_id, combo_id)
SELECT s.step_order, p.composition_id, combo.id
FROM rows
JOIN paired AS p ON p.rn = rows.rn
JOIN keyboard_layouts AS layout ON layout.apple_id = rows.apple_id
CROSS JOIN LATERAL jsonb_array_elements(rows.steps) WITH ORDINALITY AS s(step_data, step_order)
JOIN key_combos AS combo ON combo.keyboard_id = layout.id
    AND combo.modify_opt_alt = (s.step_data -> 1) ? 'option'  
    AND combo.modify_shift = (s.step_data -> 1) ? 'shift'
    AND combo.modify_caps = (s.step_data -> 1) ? 'caps'
    AND combo.modify_ctrl = (s.step_data -> 1) ? 'ctrl'
    AND combo.modify_altgr = (s.step_data -> 1) ? 'altgr'
JOIN standard_keys AS skeys ON skeys.id = combo.key_code_id
    AND skeys.key_code = (s.step_data ->> 0)::int;


DO $KATHI$
DECLARE staged int; inserted int;
BEGIN
    SELECT count(*) INTO staged FROM composition_staging;
    SELECT count(*) INTO inserted FROM compositions;
    IF staged <> inserted THEN
        RAISE EXCEPTION 'compositions: % staged, % inserted', staged, inserted;
    END IF;
END $KATHI$;

DO $KATHI$
DECLARE staged int; inserted int;
BEGIN
    SELECT sum(jsonb_array_length(steps)) INTO staged FROM composition_staging;
    SELECT count(*) INTO inserted FROM composition_steps;
    IF staged <> inserted THEN
        RAISE EXCEPTION 'compositions_steps: % staged, % inserted', staged, inserted;
    END IF;
END $KATHI$;
    
COMMIT;