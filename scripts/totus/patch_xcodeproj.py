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
MOZILLA_TEAM = "43AQ936H96"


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


def main():
    original = PBXPROJ.read_text(encoding="utf-8")
    text = unembed_extensions(original)
    text = patch_signing_and_targets(text)
    if text == original:
        print("project.pbxproj already patched")
        return 0
    PBXPROJ.write_text(text, encoding="utf-8")
    print("project.pbxproj patched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
