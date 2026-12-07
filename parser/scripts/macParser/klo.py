import re


def assemble_klo(kloRegistry, appleID, langAlpha, countryAlpha):
    klo = kloRegistry.get(appleID)

    if klo is None:
        baseKLO = f"m-{langAlpha}-{countryAlpha}"
        variantNumber = 1
        baseExists = False
        for registryKlo in kloRegistry.values():
            if registryKlo == baseKLO or re.fullmatch(rf"{re.escape(baseKLO)}-\d+", registryKlo):
                baseExists = True
                suffix = re.search(r"-(\d+)$", registryKlo)
                if suffix:
                    variantNumber = max(int(suffix.group(1)) + 1, variantNumber)
        if baseExists:
            klo = baseKLO + f"-{variantNumber}"
        else:
            klo = baseKLO
        kloRegistry[appleID] = klo
    return klo
