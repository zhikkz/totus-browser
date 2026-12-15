#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Turns the tier of a Totus CI run, and what a targeted run names, into what its simulator steps run.

Usage: ci_selection.py --tier quick|targeted|full [--client-tests WHAT] [--ui-tests WHAT] [--user-agent WHAT]
                       [--site-checks true|false] --scenarios CLASS --onboarding CLASS
       ci_selection.py --ran LOG --selected=ARGUMENTS

Tiers (docs/totus/PLAN.md, section 3):
  quick     Totus's own ClientTests: its Totus... test classes and the tests it added to upstream classes
  targeted  what the other options name; an empty option runs Totus's own ClientTests and nothing else
  full      all the ClientTests, the traffic capture with every scenario and the User-Agent comparison
Options of a targeted run (names separated by spaces or commas; all and none stand alone):
  --client-tests  all, none, or totus and ClientTests classes and tests as -only-testing takes them after
                  `ClientTests/` (totus TabManagerRestoreTabsTests/testRestoreTabs); a trailing `()` is dropped, so
                  names can be copied from the flaky test report. Each class and test must be declared in the
                  ClientTests. Swift Testing suites and their tests can be named too; a test gets its `()` back, as
                  xcodebuild needs it there.
  --ui-tests      none, all, or any of: launch (the first and second launch the capture starts with), onboarding
                  (the onboarding test) and the scenarios' tests (test9Proxy), which must be declared in the
                  scenarios' class
  --user-agent    none, all, iphone or ipad
  --site-checks   whether sites are opened in Safari and Totus too: those that use Service Workers or CreepJS (any tier)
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
  ui_expect     the hosts the capture must show looked up, which proves the scenarios that look them up ran
  ui_proxy      true when the proxy scenario runs
  ua_devices    the simulators the User-Agent is compared on, empty when none
Exits 2 on a name it does not take.

With --ran, checks instead that each -only-testing name in ARGUMENTS ran a test in LOG, the log of the xcodebuild
run that was given them: a name that matches no test makes xcodebuild run nothing for it, and pass. A test that
started counts, even if it then crashed. Exits 1 if one did not.
"""

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import flaky_history  # noqa: E402

CLIENT_TARGET = "ClientTests"
TESTS = Path(__file__).resolve().parents[3] / "firefox-ios" / "firefox-ios-tests" / "Tests"
CLIENT_SOURCES = TESTS / CLIENT_TARGET
UI_SOURCES = TESTS / "XCUITests"
PROXY_SCENARIO = "test9Proxy"
# The public hosts a scenario looks up. The capture must show them, or the scenario did not really run.
SCENARIO_HOSTS = {
    "test1BrowsePublicPages": ("example.com", "www.wikipedia.org"),
    "test5DeveloperTools": ("example.com",),
    "test7TrackerBlocking": ("www.wikipedia.org",),
    "test8ProfileListDamaged": ("example.com",),
}
DEVICES = ("iphone", "ipad")
TIERS = ("quick", "targeted", "full")
CLIENT_NAME = re.compile(r"^[A-Za-z_]\w*(/[A-Za-z_]\w*)?$")
SCENARIO_NAME = re.compile(r"^test\w*$")
DECLARED_TYPE = re.compile(r"^[ \t]*(?:@[\w.]+(?:\([^)\n]*\))?\s+)*(?:(?:final|open|public|internal|private|fileprivate|"
                           r"nonisolated)\s+)*(?:class|struct|actor)\s+(\w+)", re.MULTILINE)
DECLARED_TEST = re.compile(r"\bfunc\s+(test\w*)\s*\(")
DECLARED_FUNCTION = re.compile(r"\bfunc\s+(\w+)\s*\(")
SWIFT_TESTING = re.compile(r"^import Testing\b", re.MULTILINE)
# XCTest's two forms (-[Module.Class test] and Class.test()) and Swift Testing's (Suite/test()).
RAN_CASE = re.compile(r"Test [Cc]ase '(?:-\[\w+\.(\w+) (\w+)\]|(?:\w+[./])?(\w+)[./](\w+)\(\))' "
                      r"(?:started|passed|failed|skipped)")
ALONE = {"all", "none"}


class SelectionError(ValueError):
    pass


def names(text, default):
    """The names in an option, or `default` when it is empty."""
    found = [name for name in re.split(r"[\s,]+", text or "") if name]
    if not found:
        return [default]
    if len(found) > 1 and ALONE & set(found):
        raise SelectionError(f"all and none stand alone: {text!r}")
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


def declarations(root):
    """`(classes and structs, XCTest test functions, functions of Swift Testing files)` the Swift files under `root`
    declare."""
    types, tests, swift_testing = set(), set(), set()
    for path in sorted(root.rglob("*.swift")):
        text = path.read_text(encoding="utf-8", errors="replace")
        types |= set(DECLARED_TYPE.findall(text))
        tests |= set(DECLARED_TEST.findall(text))
        if SWIFT_TESTING.search(text):
            swift_testing |= set(DECLARED_FUNCTION.findall(text))
    return types, tests, swift_testing


def client_tests(text, default, root=CLIENT_SOURCES):
    """`(-only-testing arguments, step name)` for the ClientTests."""
    found = names(text, default)
    if found == ["all"]:
        return [f"-only-testing:{CLIENT_TARGET}"], "Run ClientTests"
    if found == ["none"]:
        return [], ""
    arguments = []
    if "totus" in found:
        tests = totus_client_tests(root)
        if not tests:
            raise SelectionError(f"no Totus tests in {root}")
        arguments += [f"-only-testing:{CLIENT_TARGET}/{test}" for test in tests]
    named = [name.removeprefix(f"{CLIENT_TARGET}/").removesuffix("()") for name in found if name != "totus"]
    if not named:
        return arguments, "Run Totus ClientTests"
    types, functions, swift_testing = declarations(root)
    for name in named:
        if not CLIENT_NAME.match(name):
            raise SelectionError(f"not a ClientTests class or test: {name!r}")
        declared, _, test = name.partition("/")
        if declared not in types:
            raise SelectionError(f"no class or struct {declared} in the ClientTests")
        if test and test not in functions | swift_testing:
            raise SelectionError(f"no test {test} in the ClientTests")
        if test and test not in functions:
            name += "()"
        if f"-only-testing:{CLIENT_TARGET}/{name}" not in arguments:
            arguments.append(f"-only-testing:{CLIENT_TARGET}/{name}")
    return arguments, "Run selected ClientTests"


def scenario_tests(scenarios, root=UI_SOURCES):
    """The tests the scenarios' class declares."""
    name = scenarios.split("/")[-1]
    files = sorted(root.rglob(f"{name}.swift"))
    if not files:
        raise SelectionError(f"no {name}.swift in {root}")
    return set(DECLARED_TEST.findall(files[0].read_text(encoding="utf-8", errors="replace")))


def hosts_of(tests):
    """The hosts the scenarios `tests` look up, each once."""
    return list(dict.fromkeys(host for test in tests for host in SCENARIO_HOSTS.get(test, ())))


def ui_tests(text, default, scenarios, onboarding, root=UI_SOURCES):
    """`(launch, -only-testing arguments, hosts to expect, proxy scenario)` for the traffic capture."""
    found = names(text, default)
    if found == ["all"]:
        everything = [f"-only-testing:{onboarding}", f"-only-testing:{scenarios}"]
        return True, everything, hosts_of(SCENARIO_HOSTS), True
    if found == ["none"]:
        return False, [], [], False
    launch, arguments, chosen = False, [], []
    declared = None
    for name in found:
        if name == "launch":
            launch = True
        elif name == "onboarding":
            arguments.append(f"-only-testing:{onboarding}")
        elif SCENARIO_NAME.match(name):
            declared = declared if declared is not None else scenario_tests(scenarios, root)
            if name not in declared:
                raise SelectionError(f"no test {name} in {scenarios}")
            arguments.append(f"-only-testing:{scenarios}/{name}")
            chosen.append(name)
        else:
            raise SelectionError(f"not launch, onboarding or a scenario test: {name!r}")
    return launch, arguments, hosts_of(chosen), PROXY_SCENARIO in chosen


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


def outputs(args, root=CLIENT_SOURCES, ui_root=UI_SOURCES):
    if args.tier == "targeted":
        options = (args.client_tests, args.ui_tests, args.user_agent)
        defaults = ("totus", "none", "none")
    else:
        options = ("", "", "")
        defaults = ("totus", "none", "none") if args.tier == "quick" else ("all", "all", "all")
    client, client_step = client_tests(options[0], defaults[0], root)
    launch, ui, expect, proxy = ui_tests(options[1], defaults[1], args.scenarios, args.onboarding, ui_root)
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
        f"ui_expect={' '.join(expect)}",
        f"ui_proxy={flag(proxy)}",
        f"ua_devices={' '.join(devices)}",
    ]


def not_run(arguments, log):
    """The -only-testing names in `arguments` that ran no test in the xcodebuild log `log`."""
    ran = {(match.group(1) or match.group(3), match.group(2) or match.group(4)) for match in RAN_CASE.finditer(log)}
    classes = {declared for declared, _ in ran}
    missing = []
    for argument in arguments:
        name = argument.removeprefix("-only-testing:")
        parts = [part.removesuffix("()") for part in name.split("/")[1:]]
        if (not parts and not ran) or (len(parts) == 1 and parts[0] not in classes) or \
                (len(parts) == 2 and tuple(parts) not in ran):
            missing.append(name)
    return missing


def check_ran(log, selected):
    if not log.exists():
        print(f"::error title=Test selection::no xcodebuild log at {log}")
        return 1
    missing = not_run(selected.split(), log.read_text(encoding="utf-8", errors="replace"))
    for name in missing:
        print(f"::error title=Test selection::{name} ran no test: check the name, and that the test plan does not "
              "skip it")
    if not missing:
        print(f"Each of the {len(selected.split())} names chosen ran a test")
    return 1 if missing else 0


def main(argv=None, root=CLIENT_SOURCES, ui_root=UI_SOURCES):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tier", choices=TIERS)
    parser.add_argument("--client-tests", default="")
    parser.add_argument("--ui-tests", default="")
    parser.add_argument("--user-agent", default="")
    parser.add_argument("--site-checks", default="false", choices=("true", "false"))
    parser.add_argument("--scenarios")
    parser.add_argument("--onboarding")
    parser.add_argument("--ran", type=Path, metavar="LOG")
    parser.add_argument("--selected", default="")
    args = parser.parse_args(argv)
    if args.ran:
        return check_ran(args.ran, args.selected)
    if not (args.tier and args.scenarios and args.onboarding):
        parser.error("--tier, --scenarios and --onboarding are needed")
    try:
        lines = outputs(args, root, ui_root)
    except SelectionError as error:
        print(f"::error title=Test selection::{error}", file=sys.stderr)
        return 2
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
