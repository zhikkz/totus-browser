#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Applies the Totus changes to firefox-ios/Client.xcodeproj/project.pbxproj.

The script is idempotent: run it again after merging upstream if the merge
brought back any of the settings it removes.

- Only the ShareTo extension stays embedded in the app (free Apple IDs allow
  10 App IDs per week, so every extension counts).
- Signing is driven by Totus.xcconfig: target-level teams, profiles and
  signing styles are removed from the Debug and Firefox configurations.
- The deployment target is raised to iOS 18.4.
- ShareTo gets the TOTUS compilation flag and the Totus entitlements.
- The app uses the TotusAppIcon set without alternate icons, and the upstream
  icon catalog and Icon Composer files are left out of the bundle.
- Release builds (the Firefox configuration) leave out the UI test fixtures, which
  include saved pages of Mozilla websites.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PBXPROJ = ROOT / "firefox-ios/Client.xcodeproj/project.pbxproj"

REMOVED_EXTENSIONS = [
    "ActionExtension",
    "CredentialProvider",
    "NotificationService",
    "WidgetKitExtension",
    "Sticker",
]
TOTUS_CONFIGURATIONS = {"Debug", "Firefox"}
SIGNING_KEYS = [
    "DEVELOPMENT_TEAM",
    "CODE_SIGN_STYLE",
    "CODE_SIGN_IDENTITY",
    '"CODE_SIGN_IDENTITY[sdk=iphoneos*]"',
    "PROVISIONING_PROFILE_SPECIFIER",
    '"PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]"',
]
DEPLOYMENT_TARGET = "18.4"
APP_ICON = "TotusAppIcon"
EXCLUDED_UPSTREAM_ICONS = ["AppIcons.xcassets", "AppIcon.icon", "AppIcon_Beta.icon", "AppIcon_Developer.icon"]
MOZILLA_TEAM = "43AQ936H96"
TEST_FIXTURES_PHASE = "D48146712E26CB3300231244"
RELEASE_GUARD = 'if [ \\"$CONFIGURATION\\" = \\"Firefox\\" ]; then exit 0; fi\\n'
# (target, parent group id, new group id, name, path relative to the parent group)
SYNCHRONIZED_GROUPS = [
    ("Client", "F84B21C01A090F8100AAB793", "7075A0000000000000000001", "Totus", "Totus/Sources"),
    ("Client", "F84B21C01A090F8100AAB793", "7075A0000000000000000004", "TotusResources", "Totus/Resources"),
    ("Client", "F84B21C01A090F8100AAB793", "7075A0000000000000000005", "TotusBlockLists", "Totus/BlockLists"),
    ("ClientTests", "F84B21D61A090F8100AAB793", "7075A0000000000000000002", "Totus", "Totus"),
    ("XCUITests", "3BFE4B081D342FB900DDF53F", "7075A0000000000000000003", "Totus", "Totus"),
]


def section(text, name):
    match = re.search(r"/\* Begin %s section \*/\n(.*?)/\* End %s section \*/" % (name, name), text, re.S)
    if not match:
        raise SystemExit(f"Missing {name} section")
    return match


def objects(body):
    return {
        m.group(1): (m.group(2), m.start(), m.end(), m.group(0))
        for m in re.finditer(r"^\t\t([0-9A-F]{24}) /\* (.*?) \*/ = \{.*?^\t\t\};\n", body, re.S | re.M)
    }


def native_target(text, name):
    for oid, (oname, _, _, obj) in objects(section(text, "PBXNativeTarget").group(1)).items():
        if oname == name:
            return oid, obj
    raise SystemExit(f"Missing target {name}")


def configuration_ids(text, target_obj):
    list_id = re.search(r"buildConfigurationList = ([0-9A-F]{24})", target_obj).group(1)
    list_obj = objects(section(text, "XCConfigurationList").group(1))[list_id][3]
    configs = re.search(r"buildConfigurations = \((.*?)\);", list_obj, re.S).group(1)
    return dict((name, oid) for oid, name in re.findall(r"([0-9A-F]{24}) /\* (.*?) \*/", configs))


def replace_object(text, sec_name, oid, transform):
    sec = section(text, sec_name)
    body = sec.group(1)
    name, start, end, obj = objects(body)[oid]
    new_obj = transform(obj)
    if new_obj == obj:
        return text
    body = body[:start] + new_obj + body[end:]
    return text[:sec.start(1)] + body + text[sec.end(1):]


def drop_lines(obj, pattern):
    return "".join(line for line in obj.splitlines(keepends=True) if not re.search(pattern, line))


def unembed_extensions(text):
    _, client = native_target(text, "Client")
    for ext in REMOVED_EXTENSIONS:
        text = re.sub(r"^\t\t\t\t[0-9A-F]{24} /\* %s\.appex in Embed App Extensions \*/,\n" % ext, "", text, flags=re.M)

    deps = objects(section(text, "PBXTargetDependency").group(1))
    remove_ids = [
        oid for oid, (_, _, _, obj) in deps.items()
        if re.search(r"target = [0-9A-F]{24} /\* (%s) \*/" % "|".join(REMOVED_EXTENSIONS), obj)
    ]
    client_id, client = native_target(text, "Client")

    def strip_deps(obj):
        for dep_id in remove_ids:
            obj = re.sub(r"^\t\t\t\t%s /\* PBXTargetDependency \*/,\n" % dep_id, "", obj, flags=re.M)
        return obj

    return replace_object(text, "PBXNativeTarget", client_id, strip_deps)


def patch_signing_and_targets(text):
    configs = objects(section(text, "XCBuildConfiguration").group(1))
    key_pattern = r"^\t\t\t\t(%s) = " % "|".join(re.escape(k) for k in SIGNING_KEYS)
    for oid, (name, _, _, _) in configs.items():
        if name in TOTUS_CONFIGURATIONS:
            text = replace_object(text, "XCBuildConfiguration", oid, lambda obj: drop_lines(obj, key_pattern))

    text = re.sub(r"^\t\t\t\tDEVELOPMENT_TEAM = %s;\n" % MOZILLA_TEAM, "", text, flags=re.M)
    text = re.sub(r"IPHONEOS_DEPLOYMENT_TARGET = (?!%s;)[0-9.]+;" % re.escape(DEPLOYMENT_TARGET),
                  f"IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};", text)

    _, share_to = native_target(text, "ShareTo")
    for name, oid in configuration_ids(text, share_to).items():
        def patch_share_to(obj, name=name):
            obj = re.sub(r'-DMOZ_TARGET_SHARETO"', '-DMOZ_TARGET_SHARETO -DTOTUS"', obj)
            if name in TOTUS_CONFIGURATIONS:
                obj = re.sub(r"CODE_SIGN_ENTITLEMENTS = [^;]+;",
                             'CODE_SIGN_ENTITLEMENTS = "$(TOTUS_SHARETO_ENTITLEMENTS)";', obj)
            return obj
        text = replace_object(text, "XCBuildConfiguration", oid, patch_share_to)
    return text


def pbx_value(value):
    return value if re.fullmatch(r"[\w.$()/]+", value) else '"%s"' % value


def set_setting(obj, key, value):
    """Sets a build setting in a XCBuildConfiguration object, keeping keys sorted."""
    obj = re.sub(r"^\t\t\t\t%s = (?:\(.*?\);|[^;\n]*;)\n" % re.escape(key), "", obj, flags=re.M | re.S)
    if value is None:
        return obj
    if isinstance(value, list):
        items = "".join("\t\t\t\t\t%s,\n" % pbx_value(v) for v in value)
        line = "\t\t\t\t%s = (\n%s\t\t\t\t);\n" % (key, items)
    else:
        line = "\t\t\t\t%s = %s;\n" % (key, pbx_value(value))
    settings = re.search(r"buildSettings = \{\n(.*?)^\t\t\t\};", obj, re.S | re.M)
    body = settings.group(1)
    position = len(body)
    for match in re.finditer(r"^\t\t\t\t(\"?[A-Za-z_][^ =]*\"?) = ", body, re.M):
        if match.group(1).strip('"') > key:
            position = match.start()
            break
    body = body[:position] + line + body[position:]
    return obj[:settings.start(1)] + body + obj[settings.end(1):]


def setting_list(obj, key):
    match = re.search(r"^\t\t\t\t%s = (\((.*?)\);|([^;\n]*);)" % re.escape(key), obj, re.M | re.S)
    if not match:
        return []
    if match.group(2) is not None:
        return [v.strip().rstrip(",").strip('"') for v in match.group(2).splitlines() if v.strip()]
    return [match.group(3).strip('"')]


def patch_app_icons(text):
    _, client = native_target(text, "Client")
    for name, oid in configuration_ids(text, client).items():
        if name not in TOTUS_CONFIGURATIONS:
            continue

        def patch(obj):
            obj = set_setting(obj, "ASSETCATALOG_COMPILER_APPICON_NAME", APP_ICON)
            obj = set_setting(obj, "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES", None)
            obj = set_setting(obj, "ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS", "NO")
            excluded = setting_list(obj, "EXCLUDED_SOURCE_FILE_NAMES")
            excluded += [name for name in EXCLUDED_UPSTREAM_ICONS if name not in excluded]
            return set_setting(obj, "EXCLUDED_SOURCE_FILE_NAMES", excluded)
        text = replace_object(text, "XCBuildConfiguration", oid, patch)
    return text


def add_synchronized_groups(text):
    for target, parent_id, group_id, name, path in SYNCHRONIZED_GROUPS:
        if group_id in text:
            continue
        sec = section(text, "PBXFileSystemSynchronizedRootGroup")
        entry = (f"\t\t{group_id} /* {name} */ = {{isa = PBXFileSystemSynchronizedRootGroup; explicitFileTypes = {{}}; "
                 f'explicitFolders = (); name = {name}; path = {pbx_value(path)}; sourceTree = "<group>"; }};\n')
        text = text[:sec.end(1)] + entry + text[sec.end(1):]

        def add_child(obj):
            return re.sub(r"(\t\t\tchildren = \(\n)", r"\g<1>\t\t\t\t%s /* %s */,\n" % (group_id, name), obj, count=1)
        text = replace_object(text, "PBXGroup", parent_id, add_child)

        target_id, _ = native_target(text, target)

        def add_to_target(obj):
            line = f"\t\t\t\t{group_id} /* {name} */,\n"
            if "fileSystemSynchronizedGroups = (" in obj:
                return obj.replace("\t\t\tfileSystemSynchronizedGroups = (\n",
                                   "\t\t\tfileSystemSynchronizedGroups = (\n" + line, 1)
            return obj.replace("\t\t\tname = ", f"\t\t\tfileSystemSynchronizedGroups = (\n{line}\t\t\t);\n\t\t\tname = ", 1)
        text = replace_object(text, "PBXNativeTarget", target_id, add_to_target)
    return text


def skip_test_fixtures_in_release(text):
    def patch(obj):
        if RELEASE_GUARD in obj:
            return obj
        return obj.replace('shellScript = "', 'shellScript = "' + RELEASE_GUARD, 1)

    return replace_object(text, "PBXShellScriptBuildPhase", TEST_FIXTURES_PHASE, patch)


def main():
    original = PBXPROJ.read_text(encoding="utf-8")
    text = unembed_extensions(original)
    text = patch_signing_and_targets(text)
    text = patch_app_icons(text)
    text = add_synchronized_groups(text)
    text = skip_test_fixtures_in_release(text)
    if text == original:
        print("project.pbxproj already patched")
        return 0
    PBXPROJ.write_text(text, encoding="utf-8")
    print("project.pbxproj patched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
