#!/usr/bin/env python3
"""Compatibility entrypoint for the PR #54 companion contract checks.

PR #55 replaced full-file identity with bounded sampled evidence and advanced
the durable schema to v33. Keep the historical validation command runnable by
delegating to the current checker instead of preserving a stale schema-32
fixture that can only produce a false failure.
"""

from pathlib import Path
import runpy


current = Path(__file__).with_name("check_bounded_companion_contracts.py")
print(f"Delegating superseded companion contracts to {current.name}.")
runpy.run_path(str(current), run_name="__main__")
