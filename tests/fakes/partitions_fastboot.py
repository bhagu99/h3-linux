"""Fake fastboot for tests/test-partitions.py: one phone (serial
$FAKE_FB_SERIAL, default SER123, bootloader unlocked unless FAKE_FB_LOCKED).
`flash` records "<partition> <sha256 of the image>" in $FAKE/flash.log.
Like the real tool, getvar answers on stderr."""
import hashlib
import os
import sys

F = os.environ["FAKE"]


def main(argv):
    if argv[0] == "devices":
        print("%s\tfastboot" % os.environ.get("FAKE_FB_SERIAL", "SER123"))
    elif argv[:2] == ["getvar", "unlocked"]:
        sys.stderr.write("unlocked: %s\nFinished. Total time: 0.001s\n"
                         % ("no" if os.environ.get("FAKE_FB_LOCKED") else "yes"))
    elif argv[0] == "flash":
        with open(argv[2], "rb") as f:
            h = hashlib.sha256(f.read()).hexdigest()
        with open(os.path.join(F, "flash.log"), "a") as f:
            f.write("%s %s\n" % (argv[1], h))
        sys.stderr.write("Sending '%s' OKAY\nWriting '%s' OKAY\n" % (argv[1], argv[1]))
    else:
        sys.stderr.write("fake fastboot: unsupported " + " ".join(argv) + "\n")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
