"""Swap media_kit's slim Android libmpv for the full build, which includes the PGS (Blu-ray image
subtitle) decoder. Never fails the build: if the package layout is not recognised it only warns."""
import glob, os, re, sys

MD5 = {  # full-<abi>.jar of libmpv-android-video-build v1.1.11
    "arm64-v8a": "86f2c8faeb66af1878b3a16f67831cb3",
    "armeabi-v7a": "93542d40e44f3afad3aa773674e8eaa5",
    "x86_64": "44b7efdbaf3626d6b24afaf5d497a369",
    "x86": "e69a9bbd7fb587deb33dd10fecc2fecc",
}
roots = {os.environ.get("PUB_CACHE", ""), os.path.expanduser("~/.pub-cache"),
         os.path.join(os.environ.get("FLUTTER_ROOT", ""), ".pub-cache")}
files = sorted({f for r in roots if r for f in glob.glob(
    f"{r}/hosted/pub.dev/media_kit_libs_android_video-*/android/build.gradle*")})
if not files:
    print("::warning::media_kit_libs_android_video build file not found, keeping the slim libmpv")
    sys.exit(0)
ABI = "arm64-v8a|armeabi-v7a|x86_64|x86"
for f in files:
    s = open(f).read()
    if "default-" not in s:
        print(f"::warning::{f}: no default-*.jar entries, keeping the slim libmpv")
        continue
    s = re.sub(rf"v1\.\d+\.\d+/default-({ABI})\.jar", r"v1.1.11/full-\1.jar", s)
    for abi, md5 in MD5.items():
        a = re.escape(abi)
        # Kotlin layout: md5 on the line after the URL; Groovy layout: "md5" on the same line
        s = re.sub(rf'(full-{a}\.jar",\s*")[0-9a-f]{{32}}(")', rf"\g<1>{md5}\g<2>", s)
        s = re.sub(rf'(full-{a}\.jar",\s*"md5":\s*")[0-9a-f]{{32}}(")', rf"\g<1>{md5}\g<2>", s)
    open(f, "w").write(s)
    print("patched", f)
    for line in s.splitlines():
        if "full-" in line or "md5" in line:
            print("   ", line.strip()[:150])
