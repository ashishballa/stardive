"""Make the runner IPA acceptable to iLoader (isideload).

isideload requires every plug-in's bundle id to extend the app's: `<app id>.<something>`.
iCTRL's build gives the .xctest exactly the runner's id (what SideStore wants), so iLoader
stops with "Extension iCTRLUITests is not part of the main app bundle identifier".
This rewrites the .xctest's id to `<runner id>.xctest`, the shape Xcode itself uses
(a test bundle and its runner never share an id there). The IPA's signature is dropped by
the change, which is fine: iLoader re-signs everything with your Apple ID.

  python -I tools/windows/fix_runner_ids.py IN.ipa [OUT.ipa]    (default OUT: IN-iloader.ipa)
"""
import plistlib
import sys
import zipfile
from pathlib import Path


def main() -> None:
    src = Path(sys.argv[1])
    dst = Path(sys.argv[2]) if len(sys.argv) > 2 else src.with_name(src.stem + "-iloader.ipa")
    with zipfile.ZipFile(src) as zin:
        names = zin.namelist()
        app_plist = next(n for n in names if n.count("/") == 2 and n.endswith(".app/Info.plist"))
        app_id = plistlib.loads(zin.read(app_plist))["CFBundleIdentifier"]
        changed = []
        with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
            for info in zin.infolist():
                data = zin.read(info)
                parts = info.filename.split("/")
                is_plugin_plist = (len(parts) == 5 and parts[2] == "PlugIns" and parts[4] == "Info.plist")
                if is_plugin_plist:
                    fmt = plistlib.FMT_BINARY if data.startswith(b"bplist") else plistlib.FMT_XML
                    plist = plistlib.loads(data)
                    old = plist.get("CFBundleIdentifier", "")
                    if not (old.startswith(app_id) and len(old) > len(app_id)):
                        new = f"{app_id}.{Path(parts[3]).suffix.lstrip('.') or 'plugin'}"
                        plist["CFBundleIdentifier"] = new
                        data = plistlib.dumps(plist, fmt=fmt)
                        changed.append(f"{parts[3]}: {old} -> {new}")
                # Drop the old signatures of anything we touched; iLoader writes new ones.
                zout.writestr(info, data)
    print(f"app id: {app_id}")
    print("\n".join(changed) or "nothing needed changing")
    print(f"wrote {dst}")


if __name__ == "__main__":
    main()
