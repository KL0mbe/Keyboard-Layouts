BEGIN;

CREATE TABLE countries(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
country TEXT NOT NULL,
native_name TEXT NOT NULL UNIQUE,
iso_3166 TEXT NOT NULL
);

CREATE TABLE languages(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
name TEXT NOT NULL UNIQUE,
native_name TEXT UNIQUE,
iso_639 TEXT NOT NULL UNIQUE
);

CREATE TABLE characters(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
character TEXT NOT NULL UNIQUE,
unicode_code TEXT UNIQUE,
unicode_name TEXT UNIQUE
);

CREATE TABLE letter_layouts(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
name TEXT NOT NULL UNIQUE
);

CREATE TABLE key_groups(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
name TEXT NOT NULL UNIQUE
);

CREATE TABLE layout_status(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
status TEXT NOT NULL UNIQUE
);

CREATE TABLE platforms( id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
name TEXT NOT NULL UNIQUE
);

CREATE TABLE physical_keys(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
platform_id INTEGER NOT NULL REFERENCES platforms(id),
key_code INTEGER NOT NULL,
group_id INTEGER REFERENCES key_groups(id),
UNIQUE(platform_id, key_code)
);


CREATE TABLE keyboard_layouts(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
platform_id INTEGER NOT NULL REFERENCES platforms(id),
language_id INTEGER NOT NULL REFERENCES languages(id),
country_id INTEGER NOT NULL REFERENCES countries(id),
layout_id INTEGER NOT NULL REFERENCES letter_layouts(id),
status_id INTEGER NOT NULL REFERENCES layout_status(id),
english_name TEXT NOT NULL,
native_name TEXT NOT NULL,
klo TEXT NOT NULL UNIQUE,
klid TEXT UNIQUE,
apple_id TEXT UNIQUE,
created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
modified_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE key_combos(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
output_char_id INTEGER REFERENCES characters(id),
key_code_id INTEGER NOT NULL REFERENCES physical_keys(id),
keyboard_id INTEGER NOT NULL REFERENCES keyboard_layouts(id),
modify_opt_alt BOOL NOT NULL,
modify_shift BOOL NOT NULL,
modify_caps BOOL NOT NULL,
modify_ctrl BOOL NOT NULL,
modify_altgr BOOL NOT NULL,
created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
modified_at TIMESTAMPTZ NOT NULL DEFAULT now(),
UNIQUE(key_code_id, keyboard_id, modify_opt_alt, modify_shift, modify_ctrl, modify_caps, modify_altgr)
);

CREATE TABLE compositions(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
output_char_id INTEGER NOT NULL REFERENCES characters(id),
keyboard_id INTEGER NOT NULL REFERENCES keyboard_layouts(id)
);

CREATE TABLE composition_steps(
id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
step INTEGER NOT NULL,
composition_id INTEGER NOT NULL REFERENCES compositions(id),
combo_id INTEGER NOT NULL REFERENCES key_combos(id),
UNIQUE(step, composition_id)
);

CREATE INDEX ON key_combos(keyboard_id, output_char_id);
CREATE INDEX ON composition_steps(composition_id);
CREATE INDEX ON composition_steps(combo_id);
CREATE INDEX ON compositions(output_char_id, keyboard_id);

COMMIT;