import config


def recursive_steps(root, state, actionIdToCombo, visited=frozenset()):
    if state in visited:
        return []
    result = []
    for action in root.findall("actions/action"):
        for when in action:
            if when.get("next") == state:
                if when.get("output") is not None:
                    continue
                entries = actionIdToCombo.get(action.get("id"))
                if not entries:
                    continue
                if when.get("state") == "none":
                    before = [[]]
                else:
                    before = recursive_steps(root, when.get("state"), actionIdToCombo, visited | {state})

                for path in before:
                    for entry in entries:
                        result.append(path + [entry])
    return result


def extract_dead_keys(root, characters, actionIDToCombo, compositions, finalAppleID, keyCombos):
    for action in root.findall("actions/action"):
        for when in action.findall("when"):
            if when.get("state") != "none" and when.get("output"):
                output = when.get("output")
                characters[output] = config.get_unicode_char_data(output)
                resolver_entry = actionIDToCombo.get(action.get("id"))
                if not resolver_entry:
                    continue
                primers = recursive_steps(root, when.get("state"), actionIDToCombo)
                if not primers:
                    continue

                for resolver in resolver_entry:
                    for primer in primers:
                        steps = primer + [resolver]
                        for code, mods in steps:
                            if (finalAppleID, code, mods) not in keyCombos:
                                keyCombos[(finalAppleID, code, mods)] = {"output": None}
                        compositions.append(
                            [
                                when.get("output"),
                                finalAppleID,
                                steps,
                                ]
                        )
