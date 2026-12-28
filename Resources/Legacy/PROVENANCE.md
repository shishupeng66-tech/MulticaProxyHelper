# Verified launch core

network_runtime.py is a byte-for-byte copy of the previously deployed and task-tested per-app launcher, including its missing-child-process fix. SHA256: 99560c443d6e690e83f322411d06a247074933fa5695c75f3884d985915596ef.

The original installed launcher, launch agent and configuration are not replaced. Build 6 bridge.py preserves discovery/proxy readiness from the original core and delegates launch to recovery.py. recovery.py adds bounded official-API lifecycle recovery with fail-closed task checks, identity validation, locking and cooldown. The historical core remains unchanged for regression comparison.

A one-time local migration reads only the old launcher's network settings, never its logs or account files. No personal network values are included in the product resources.

The private relocatable CPython distribution is a build dependency from the official python-build-standalone project (Astral): https://github.com/astral-sh/python-build-standalone/releases/tag/20251217 . Both archive hashes are pinned in Scripts/fetch-python.py and recorded in python-manifest.json. Python and bundled third-party license notices are retained inside the private runtime, including lib/python3.12/LICENSE.txt. This runtime is never installed system-wide and is launched with isolated mode (-I), without site/user imports or bytecode writes (-B). No pip command is executed by this tool.
