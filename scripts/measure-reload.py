#!/usr/bin/env python3
"""Measures live-reload latency in the Release app (a release check, like measure-open.sh).

Launches Hashmark with tracing on, then changes the open file from this separate
process the way other tools do (append, in-place rewrite, atomic rename, delete +
recreate). The app logs when each change reached the editor and the preview; latency
is that timestamp minus the moment this script started writing.

    scripts/measure-reload.py            (builds Release first)
Exits 1 if any reload takes 150 ms or more.
"""
import os, queue, re, subprocess, sys, tempfile, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "build/DerivedData/Build/Products/Release/Hashmark.app/Contents/MacOS/Hashmark")
BUDGET_MS = 150

def build():
    subprocess.run(["xcodebuild", "-project", "Hashmark.xcodeproj", "-scheme", "Hashmark", "-configuration", "Release",
                    "-derivedDataPath", "build/DerivedData", "build"], cwd=ROOT, check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def main():
    build()
    work = tempfile.mkdtemp(prefix="hashmark-reload-")
    path = os.path.join(work, "Live.md")
    text = "# Live reload\n\n" + "\n\n".join(f"Paragraph {i} with some **bold** text." for i in range(1, 80)) + "\n"
    open(path, "w").write(text)
    env = dict(os.environ, HASHMARK_TRACE_OPEN="1", MDR_UI_TESTING="1", MDR_OPEN_FILE=path, MDR_VIEW_MODE="1")
    proc = subprocess.Popen([APP, "-ApplePersistenceIgnoreState", "YES"], env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True, bufsize=1)
    lines = queue.Queue()
    threading.Thread(target=lambda: [lines.put(l) for l in proc.stdout], daemon=True).start()

    def wait_for(pattern, timeout=5.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                line = lines.get(timeout=max(0.01, deadline - time.time()))
            except queue.Empty:
                break
            m = re.search(pattern, line)
            if m:
                return m
        return None

    failures = 0
    try:
        if not wait_for(r"preview content shown", 15):
            print("FAIL: document never opened"); return 1
        time.sleep(1.0)

        def scenario(name, write):
            nonlocal failures
            while not lines.empty():
                lines.get_nowait()
            t0 = time.time()
            mark = write()  # a write that pauses first returns when its final write started
            t0 = mark or t0
            editor = wait_for(r"LIVE-RELOAD reload applied=([\d.]+)")
            preview = wait_for(r"LIVE-RELOAD-PREVIEW shown=([\d.]+)")
            if not editor or not preview:
                print(f"FAIL {name}: no reload logged"); failures += 1; return
            e = (float(editor.group(1)) - t0) * 1000
            p = (float(preview.group(1)) - t0) * 1000
            ok = e < BUDGET_MS and p < BUDGET_MS
            failures += 0 if ok else 1
            print(f"{'PASS' if ok else 'FAIL'} {name:18s} editor {e:6.1f} ms   preview {p:6.1f} ms")
            time.sleep(1.8)

        counter = [0]
        def changed(paragraph, label):
            # A different edit every time, so each write really changes the file.
            counter[0] += 1
            return open(path).read().replace(f"Paragraph {paragraph} ", f"Paragraph {paragraph} ({label} {counter[0]}) ", 1)
        def append():
            with open(path, "a") as f: f.write(f"\n## Appended {time.time()}\n\nBy an agent.\n")
        def rewrite():
            data = changed(10, "rewritten")
            with open(path, "w") as f: f.write(data)
        def atomic():
            data = changed(20, "atomic")
            tmp = os.path.join(work, ".Live.md.tmp")
            with open(tmp, "w") as f: f.write(data)
            os.rename(tmp, path)
        def recreate():
            data = changed(30, "recreated")
            os.remove(path); time.sleep(0.05)
            mark = time.time()
            with open(path, "w") as f: f.write(data)
            return mark

        for name, fn in [("append", append), ("in-place rewrite", rewrite), ("atomic rename", atomic),
                         ("delete + recreate", recreate)]:
            for _ in range(3):
                scenario(name, fn)
    finally:
        proc.terminate()
    print("OK: every reload under %d ms" % BUDGET_MS if failures == 0 else f"FAILED: {failures}")
    return 0 if failures == 0 else 1

if __name__ == "__main__":
    sys.exit(main())
