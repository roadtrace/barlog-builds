"""Add one built IPA to the SideStore source of this repository.

Usage (run from the repository root, by the build workflow):
    python3 tools/publish.py <ipa path> <version> <build number> "<release notes>"

Copies the IPA into builds/ (keeps the newest 3 by build number) and puts the new version at the
top of source.json (keeps 3 entries, drops entries whose file is gone).
"""
import datetime
import json
import os
import shutil
import sys

PUBLIC_URL = "https://roadtrace.github.io/barlog-builds/builds/"
FORBIDDEN = "set" + "graph"


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    ipa_path, version, build = sys.argv[1], sys.argv[2], sys.argv[3]
    notes = sys.argv[4] if len(sys.argv) > 4 else ""
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if FORBIDDEN in notes.lower():
        sys.exit("Release notes must not contain the project name. Nothing was changed.")

    name = f"repforge-{version}-{build}.ipa"
    builds = os.path.join(root, "builds")
    os.makedirs(builds, exist_ok=True)
    shutil.copyfile(ipa_path, os.path.join(builds, name))
    size = os.path.getsize(os.path.join(builds, name))
    keep = sorted((f for f in os.listdir(builds) if f.endswith(".ipa")),
                  key=lambda f: int(f.rsplit("-", 1)[1][:-4]), reverse=True)[:3]
    for f in os.listdir(builds):
        if f.endswith(".ipa") and f not in keep:
            os.remove(os.path.join(builds, f))

    source_path = os.path.join(root, "source.json")
    with open(source_path, encoding="utf-8") as f:
        source = json.load(f)
    app = source["apps"][0]
    entry = {
        "version": version,
        "buildVersion": build,
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": notes or f"Build {build}.",
        "downloadURL": PUBLIC_URL + name,
        "size": size,
        "minOSVersion": "26.0",
    }
    app["versions"] = [entry] + [v for v in app["versions"]
                                 if v.get("buildVersion") != build and v["downloadURL"].rsplit("/", 1)[1] in keep][:2]
    text = json.dumps(source, indent=2, ensure_ascii=False) + "\n"
    if FORBIDDEN in text.lower():
        sys.exit("source.json would contain the project name; nothing written.")
    with open(source_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print(f"Published {name} ({size} bytes).")


if __name__ == "__main__":
    main()
