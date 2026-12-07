from macParser.layoutLocale import extract_country_language
from macParser.modifiers import extract_modifiers
from macParser.deadKeys import extract_dead_keys
from macParser.keyParser import extract_keys
from cleaners.xmlCleaner import cleanLayout
from macParser.writers import write_files
from macParser.klo import assemble_klo
import xml.etree.ElementTree as ET
import config
import json
import csv

countries = {}
languages = {}
characters = {}
keyCombos = {}
compositions = []

kloRegistry = {}

with open(config.parserDir / "TISNames/loctable.json", newline="", encoding="utf-8") as f:
    loctable = json.load(f)

with open(config.parserDir / "scripts/kloRegistry.csv", "r", newline="", encoding="utf-8") as f:
    data = csv.DictReader(f)
    for row in data:
        # noinspection PyTypeChecker
        kloRegistry[row["source_id"]] = row["klo"]

loctable_keys = {
    key.lower().replace(" ", "").replace("-", "").replace("_", ""): key for key in loctable["en"].keys()
}

with open(config.logsDir / "layouts.csv", "w", newline="", encoding="utf-8") as f:
    writer = csv.writer(f, lineterminator="\n")
    writer.writerow(
        [
            "platform",
            "language",
            "country",
            "layout",
            "status",
            "english_name",
            "native_name",
            "klo",
            "klid",
            "apple_id",
        ]
    )

    path = config.parserDir / "macLayouts"
    if not any(path.glob("*.keylayout")):
        raise FileNotFoundError(f"no .keylayout files in {path}")
    for file in path.glob("*.keylayout"):
        if file.stem in config.EXCLUDED_LAYOUTS or file.stem.startswith(config.EXCLUDED_PREFIXES):
            continue
        root = ET.fromstring(cleanLayout(file))

        # get modifiers
        modifiersMap, baseIndex, mapSet = extract_modifiers(root, file)

        # Associate layouts with their appleIDs
        finalAppleID = file.stem

        actionIDToCombo = {}
        baseKey = {}
        # get the base keys
        extract_keys(root=root, mapSet=mapSet, index=baseIndex, baseIndex=baseIndex, baseKey=baseKey,
                     modifiers_set=frozenset(), actionIDToCombo=actionIDToCombo, characters=characters,
                     keyCombos=keyCombos, finalAppleID=finalAppleID, )

        # get the modified keys
        for targets, modifier in modifiersMap.items():
            extract_keys(root=root, mapSet=mapSet, index=modifier, baseIndex=baseIndex, baseKey=baseKey,
                         modifiers_set=targets, actionIDToCombo=actionIDToCombo, characters=characters,
                         keyCombos=keyCombos, finalAppleID=finalAppleID, )

        # extract Dead Keys
        extract_dead_keys(root, characters, actionIDToCombo, compositions, finalAppleID, keyCombos)

        # Set country and language
        langAlpha, countryAlpha, country, nativeCountry = extract_country_language(finalAppleID, languages, countries)

        # get letter layout
        qwertyRow = "".join(baseKey.get(code, "?") for code in config.LetterRow)
        if qwertyRow in config.LetterLayouts:
            layout = config.LetterLayouts[qwertyRow]
        else:
            layout = "other"

        # get native name
        nativeNames = loctable.get(langAlpha) or loctable.get("en")
        stem = finalAppleID.split(".")[-1]
        norm = stem.lower().replace(" ", "").replace("-", "").replace("_", "")
        key = loctable_keys.get(norm)
        nativeDisplayName = nativeNames.get(key)

        # assemble KLO
        klo = assemble_klo(kloRegistry, finalAppleID, langAlpha, countryAlpha)

        # platform,lang,country,layout,status,english_name,display_name,klo,klid,apple
        writer.writerow(
            [
                "macOS",
                langAlpha,
                nativeCountry if country is not None else "X",
                layout,
                "active",
                root.get("name"),
                nativeDisplayName,
                klo,
                None,
                finalAppleID,
            ]
        )

write_files(config.logsDir, countries, languages, characters, keyCombos, compositions, kloRegistry)
print("Wrote all files")
