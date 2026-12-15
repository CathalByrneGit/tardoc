"""Helpers for the probe registry that sits beside the station pipeline.

No target calls these -- the pipeline is R -- but the operations team runs them
when a probe is swapped, so they live (and are documented) with it.
"""

import csv
from datetime import date

# Probes are rated for -40 to 85 C; clean_readings() drops anything outside.
RATED_RANGE_C = (-40, 85)


def load_registry(path):
    """Read the probe registry CSV into a dict keyed by probe id.

    Each row has the probe id, its station, and the date it was installed.
    """
    with open(path, newline="") as fh:
        return {row["probe_id"]: row for row in csv.DictReader(fh)}


def probes_due_for_service(registry, today=None, max_age_days=365):
    """Return the ids of probes installed more than ``max_age_days`` ago."""
    today = today or date.today()
    due = []
    for probe_id, row in registry.items():
        installed = date.fromisoformat(row["installed"])
        if (today - installed).days > max_age_days:
            due.append(probe_id)
    return sorted(due)


def describe_probe(registry, probe_id):
    """One-line description of a probe, for the weekly report."""
    row = registry[probe_id]
    return f"{probe_id} at {row['station']} (installed {row['installed']})"
