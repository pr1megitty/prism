"""Swap media_kit's slim Android libmpv for the full build, which includes the PGS (Blu-ray image
subtitle) decoder. Never fails the build: if the package layout is not recognised it only warns."""
import glob, os, re, sys

MD5 = {  # full-<abi>.jar of libmpv-android-video-build v1.1.11
    "arm64-v8a": "86f2c8faeb66af1878b3a16f67831cb3",
    "armeabi-v7a": "93542d40e44f3afad3aa773674e8eaa5",
    "x86_64": "44b7efdbaf3626d6b24afaf5d497a369",
    "x86": "e69a9bbd7fb587deb33dd10fecc2fecc",
}
pub = os.environ.get("PUB_CACHE", os.path.expanduser("~/.pub-cache"))
files = glob.glob(f"{pub}/hosted/pub.dev/media_kit_libs_android_video-*/android/build.gradle.kts")
if not files:
    print("::warning::media_kit_libs_android_video not found, keeping the slim libmpv")
    sys.exit(0)
for f in files:
    s = open(f).read()
    if "download/v1.1.11/default-" not in s:
        print(f"::warning::{f}: unexpected libmpv version, keeping the slim libmpv")
        continue
    s = re.sub(r"default-(arm64-v8a|armeabi-v7a|x86_64|x86)\.jar", r"full-\1.jar", s)
    for abi, md5 in MD5.items():
        s = re.sub(rf'(full-{re.escape(abi)}\.jar",\s*")[0-9a-f]{{32}}(")', rf"\g<1>{md5}\g<2>", s)
    open(f, "w").write(s)
    print("patched", f)
