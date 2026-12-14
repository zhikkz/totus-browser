#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Turns the tier of a Totus CI run, and what a targeted run names, into what its simulator steps run.

Usage: ci_selection.py --tier quick|targeted|full [--client-tests WHAT] [--ui-tests WHAT] [--user-agent WHAT]
                       [--site-checks true|false] --scenarios CLASS --onboarding CLASS

Tiers (docs/totus/PLAN.md, section 3):
  quick     Totus's own ClientTests: its Totus... test classes and the tests it added to upstream classes
  targeted  what the other options name; an empty option runs Totus's own ClientTests and nothing else
  full      all the ClientTests, the traffic capture with every scenario and the User-Agent comparison
Options of a targeted run (names separated by spaces or commas; all, none and totus stand alone):
  --client-tests  totus, all, none, or ClientTests classes and tests as -only-testing takes them after
                  `ClientTests/` (TotusProfileManagerTests TabManagerTests/testRestoreTabs); a trailing `()` is
                  dropped, so names can be copied from the flaky test report
  --ui-tests      none, all, or any of: launch (the first and second launch the capture starts with), onboarding
                  (the onboarding test) and the scenarios' tests (test9Proxy)
  --user-agent    none, all, iphone or ipad
  --site-checks   whether the sites that use Service Workers are opened too (any tier)
  --scenarios     the traffic scenarios' class as -only-testing takes it (XCUITests/TotusTrafficScenarioTests)
  --onboarding    the onboarding test's class (XCUITests/TotusOnboardingTextTests)

Prints `name=value` lines for $GITHUB_OUTPUT:
  client_tests  the -only-testing arguments of the ClientTests, empty when none run
  client_step   the name of the step that runs them: `Run ClientTests` only when all of them run, which is what
                flaky_history.py counts as a run
  ui_build      true when the UI tests are built
  ui_run        true when the traffic capture runs
  ui_launch     true when the capture starts with the first and second launch
  ui_tests      the -only-testing arguments of the UI tests in the capture, empty when none run
  ui_full       true when the capture runs everything
  ui_proxy      true when the proxy scenario runs
  ua_devices    the simulators the User-Agent is compared on, empty when none
Exits 2 on a name it does not take.
"""

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import flaky_history  # noqa: E402

CLIENT_TARGET = "ClientTests"
CLIENT_SOURCES = Path(__file__).resolve().parents[3] / "firefox-ios" / "firefox-ios-tests" / "Tests" / CLIENT_TARGET
PROXY_SCENARIO = "test9Proxy"
DEVICES = ("iphone", "ipad")
TIERS = ("quick", "targeted", "full")
CLIENT_NAME = re.compile(r"^[A-Za-z_]\w*(/[A-Za-z_]\w*)?$")
SCENARIO_NAME = re.compile(r"^test\w*$")
ALONE = {"all", "none", "totus"}


class SelectionError(ValueError):
    pass


def names(text, default):
    """The names in an option, or `default` when it is empty."""
    found = [name for name in re.split(r"[\s,]+", text or "") if name]
    if not found:
        return [default]
    if len(found) > 1 and ALONE & set(found):
        raise SelectionError(f"all, none and totus stand alone: {text!r}")
    return found


def totus_client_tests(root=CLIENT_SOURCES):
    """Totus's own ClientTests as -only-testing names: its Totus...Tests classes, then the tests it added to upstream
    classes inside `#if TOTUS`."""
    classes, added = set(), set()
    for path in sorted(root.rglob("*.swift")):
        text = path.read_text(encoding="utf-8", errors="replace")
        for line in text.splitlines():
            declared = flaky_history.CLASS.match(line)
            if declared and declared.group(1).startswith("Totus") and declared.group(1).endswith("Tests"):
                classes.add(declared.group(1))
        added |= {test.removesuffix("()") for test in flaky_history.totus_tests_in(text)}
    return sorted(classes) + sorted(test for test in added if test.split("/")[0] not in classes)


def client_tests(text, default, root=CLIENT_SOURCES):
    """`(-only-testing arguments, step name)` for the ClientTests."""
    found = names(text, default)
    if found == ["all"]:
        return [f"-only-testing:{CLIENT_TARGET}"], "Run ClientTests"
    if found == ["none"]:
        return [], ""
    if found == ["totus"]:
        tests = totus_client_tests(root)
        if not tests:
            raise SelectionError(f"no Totus tests in {root}")
        return [f"-only-testing:{CLIENT_TARGET}/{test}" for test in tests], "Run Totus ClientTests"
    arguments = []
    for name in found:
        name = name.removeprefix(f"{CLIENT_TARGET}/").removesuffix("()")
        if not CLIENT_NAME.match(name):
            raise SelectionError(f"not a ClientTests class or test: {name!r}")
        arguments.append(f"-only-testing:{CLIENT_TARGET}/{name}")
    return arguments, "Run selected ClientTests"


def ui_tests(text, default, scenarios, onboarding):
    """`(launch, -only-testing arguments, everything, proxy scenario)` for the traffic capture."""
    found = names(text, default)
    if found == ["all"]:
        return True, [f"-only-testing:{onboarding}", f"-only-testing:{scenarios}"], True, True
    if found == ["none"]:
        return False, [], False, False
    launch, arguments, proxy = False, [], False
    for name in found:
        if name == "launch":
            launch = True
        elif name == "onboarding":
            arguments.append(f"-only-testing:{onboarding}")
        elif SCENARIO_NAME.match(name):
            arguments.append(f"-only-testing:{scenarios}/{name}")
            proxy = proxy or name == PROXY_SCENARIO
        else:
            raise SelectionError(f"not launch, onboarding or a scenario test: {name!r}")
    return launch, arguments, False, proxy


def user_agent(text, default):
    """The simulators the User-Agent is compared on."""
    found = names(text, default)
    if found == ["all"]:
        return list(DEVICES)
    if found == ["none"]:
        return []
    for name in found:
        if name not in DEVICES:
            raise SelectionError(f"not iphone or ipad: {name!r}")
    return [device for device in DEVICES if device in found]


def outputs(args, root=CLIENT_SOURCES):
    if args.tier == "targeted":
        options = (args.client_tests, args.ui_tests, args.user_agent)
        defaults = ("totus", "none", "none")
    else:
        options = ("", "", "")
        defaults = ("totus", "none", "none") if args.tier == "quick" else ("all", "all", "all")
    client, client_step = client_tests(options[0], defaults[0], root)
    launch, ui, ui_full, proxy = ui_tests(options[1], defaults[1], args.scenarios, args.onboarding)
    devices = user_agent(options[2], defaults[2])
    site_checks = args.site_checks == "true"

    def flag(value):
        return "true" if value else "false"

    return [
        f"client_tests={' '.join(client)}",
        f"client_step={client_step}",
        f"ui_build={flag(launch or ui or devices or site_checks)}",
        f"ui_run={flag(launch or ui)}",
        f"ui_launch={flag(launch)}",
        f"ui_tests={' '.join(ui)}",
        f"ui_full={flag(ui_full)}",
        f"ui_proxy={flag(proxy)}",
        f"ua_devices={' '.join(devices)}",
    ]


def main(argv=None, root=CLIENT_SOURCES):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tier", required=True, choices=TIERS)
    parser.add_argument("--client-tests", default="")
    parser.add_argument("--ui-tests", default="")
    parser.add_argument("--user-agent", default="")
    parser.add_argument("--site-checks", default="false", choices=("true", "false"))
    parser.add_argument("--scenarios", required=True)
    parser.add_argument("--onboarding", required=True)
    args = parser.parse_args(argv)
    try:
        lines = outputs(args, root)
    except SelectionError as error:
        print(f"::error title=Test selection::{error}", file=sys.stderr)
        return 2
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
