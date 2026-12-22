"""Author length controls inside the copied full-body generator only."""

import json
import sys
from pathlib import Path

import numpy as np


def elongate(generator, reference, fraction):
    if (
        generator.resolve()
        == Path(__file__).resolve().parents[1] / "build-alt-model.py"
    ):
        raise ValueError("Use the scratch package")
    rig = json.loads((reference / "rig.json").read_text())["L"]
    chains = np.split(np.asarray(rig["local"])[:24], [4, 9, 14, 19])
    text = generator.read_text()
    # The thumb has no middle phalanx. Preserve every hinge direction.
    for chain in chains[1:]:
        lengths = np.linalg.norm(np.diff(chain[1:], axis=0), axis=1)
        factor = 1 + float(fraction) * lengths[1] / lengths.sum()
        chain[2:] = chain[1] + (chain[2:] - chain[1]) * factor
    fingers = [c[-3:].tolist() for c in chains]
    a = text.index("fingers = np.array(")
    b = text.index("def arm(", a)
    generator.write_text(text[:a] + f"fingers = np.array({fingers!r})\n\n\n" + text[b:])


if __name__ == "__main__":
    elongate(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
