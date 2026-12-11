#!/usr/bin/env python3
"""Exercise the PAPPL path against a socket sink: quality modes and print style.

No hardware. Starts a throwaway sister-printer-app, submits test_fixtures/flag.png
at draft/normal/high, and checks the PJL envelope plus that the page was
dithered (mixed bytes). Then checks print-style: Sunflower by default, Pencil
and Newspaper per job, Newspaper as a stored default, and that default
surviving a restart; each
style's size setting; and the other settings: toner saving per mode, the
user's ink curve, and the AirPrint (Bonjour) name, including turning it off.
Exit non-zero on failure.
"""

import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "build" / "sister-printer-app"
DECODE = ROOT / "Scripts" / "decode_job.py"
FIXTURE = ROOT / "test_fixtures" / "flag.png"

# A small PNG with print-scaling=none only blackens the image box, and
# mode 1030 omits trailing white, so decoded width is the content, not A4.
# Draft must still be half of Normal (300 vs 600 dpi).


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def sink_server(port, outfile, stop):
    """Accept connections until `stop` is set; keep the last mode-1030 job."""
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(5)
    srv.settimeout(0.3)
    while not stop.is_set():
        try:
            conn, _ = srv.accept()
        except socket.timeout:
            continue
        # HQ1200 is buffered before the first write; under Rosetta or load it
        # can take longer than two seconds to render a page.
        conn.settimeout(15.0)
        buf = bytearray()
        try:
            while True:
                chunk = conn.recv(65536)
                if not chunk:
                    break
                buf.extend(chunk)
                if b"@PJL" in chunk:
                    conn.sendall(
                        b"\x1b%-12345X@PJL INFO STATUS\r\nCODE=10001\r\n"
                        b'DISPLAY="READY           "\r\nONLINE=TRUE\r\n\x0c'
                        b"@PJL INFO PAGECOUNT\r\nPAGECOUNT=100\r\n\x0c"
                        b"@PJL INFO DRUMLIFE\r\nDRUMLIFE=100\r\n\x0c"
                        b"@PJL ECHO SisterHL2030\r\n\x0c"
                    )
        except OSError:
            pass
        finally:
            conn.close()
        if b"\x1b*b1030m" in buf:
            Path(outfile).write_bytes(bytes(buf))
    srv.close()


def wait_port(port, timeout=15):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), 0.3):
                return True
        except OSError:
            time.sleep(0.2)
    return False


def decode_stats(prn):
    out = subprocess.check_output(
        [sys.executable, str(DECODE), str(prn)], text=True
    )
    stats = {}
    for line in out.splitlines():
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        stats[k.strip()] = v.strip()
    mixed = float(stats.get("mixed bytes", "0").split("%")[0])
    width = int(stats.get("bytes/line", "0  (width 0").split("width")[-1].split()[0])
    rows = int(stats.get("rows", "0"))
    return out, mixed, width, rows


def decode_bitmap(prn, pbm):
    """Decode a job back to its rows of bits, as lists of 0/1 per pixel."""
    subprocess.check_output(
        [sys.executable, str(DECODE), str(prn), str(pbm)], text=True
    )
    data = pbm.read_bytes()
    # P4 header: magic, width, height, then packed rows.
    fields = []
    pos = 2
    while len(fields) < 2:
        while pos < len(data) and data[pos : pos + 1].isspace():
            pos += 1
        if data[pos : pos + 1] == b"#":
            while data[pos : pos + 1] not in (b"\n", b""):
                pos += 1
            continue
        start = pos
        while pos < len(data) and not data[pos : pos + 1].isspace():
            pos += 1
        fields.append(int(data[start:pos]))
    pos += 1
    width, height = fields
    stride = (width + 7) // 8
    return width, height, data[pos:], stride


def check_hq1200_grid(job, work):
    """HQ1200 must be dithered at 1200x600, not at 600 and pixel-doubled.

    Two things follow from that and from nothing else: every row appears
    exactly twice (the vertical half is replication the bitmap format
    demands), and adjacent column pairs are NOT all identical (the
    horizontal half is real 1200 dpi halftone detail, which is precisely
    what pixel-doubling a 600 dpi dither could never produce).
    """
    failures = 0
    width, height, bits, stride = decode_bitmap(job, work / "high.pbm")
    rows = [bits[i * stride : (i + 1) * stride] for i in range(height)]
    band = range(height // 3, height // 3 + 200, 2)
    if any(rows[y] != rows[y + 1] for y in band):
        print("FAIL: high: rows are not emitted in identical pairs; the "
              "dither did not run on the 1200x600 grid", file=sys.stderr)
        failures += 1
    if all(rows[y] == rows[y + 2] for y in band):
        print("FAIL: high: every other row is identical too, so the page "
              "carries no vertical detail at all", file=sys.stderr)
        failures += 1
    # Column pairs: pixel-doubling a 600 dpi dither makes bit 2k == bit 2k+1
    # for every k. Real 1200x600 halftoning breaks that on most rows.
    split_pairs = 0
    for y in band:
        row = rows[y]
        for byte in row[stride // 4 : stride // 2]:
            for shift in (6, 4, 2, 0):
                pair = (byte >> shift) & 0b11
                if pair in (0b01, 0b10):
                    split_pairs += 1
    if split_pairs == 0:
        print("FAIL: high: no split column pair anywhere; the 1-bit page was "
              "pixel-doubled from 600 dpi rather than halftoned at 1200",
              file=sys.stderr)
        failures += 1
    else:
        print(f"ok high: {split_pairs} split column pairs (real 1200 dpi "
              f"halftone detail), rows in exact pairs")
    return failures


def start_server(work, ipp_port, env):
    """Start sister-printer-app on `ipp_port`, state and logs under `work`."""
    return subprocess.Popen(
        [
            str(APP),
            "server",
            "-o",
            f"server-port={ipp_port}",
            "-o",
            f"spool-directory={work / 'spool'}",
            "-o",
            f"log-file={work / 'server.log'}",
            "-o",
            "log-level=info",
        ],
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def submit_capture(ipp_port, current, options=()):
    """Submit the fixture with `-o` options; return the job the sink kept."""
    if current.exists():
        current.unlink()
    cmd = [str(APP), "submit", "-u", f"ipp://127.0.0.1:{ipp_port}/",
           "-d", "preview"]
    for option in options:
        cmd += ["-o", option]
    subprocess.check_call(cmd + [str(FIXTURE)], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL)
    deadline = time.time() + 40
    while time.time() < deadline:
        if current.is_file() and current.stat().st_size > 200:
            time.sleep(1.5)
            break
        time.sleep(0.4)
    return current.read_bytes() if current.is_file() else b""


def style_logged(log, since, style, source, screen):
    """True when the server log, past offset `since`, has the job line for it."""
    text = log.read_text(errors="replace")[since:] if log.is_file() else ""
    return f"Print style '{style}' ({source}): {screen} screen." in text


def check_print_style(work, ipp_port, env, procs, normal_job):
    """print-style picks the screen per job, and its default is persistent.

    `normal_job` is the Normal-quality page printed earlier with nothing set,
    i.e. Sunflower at its calibrated spacing. Restarts the server, so the
    caller's `procs` is updated.
    """
    failures = 0
    current = work / "current.prn"
    log = work / "server.log"
    # The printer's own URI: with -u, `modify` addresses exactly that URI and
    # ignores -d.
    uri = f"ipp://127.0.0.1:{ipp_port}/ipp/print/preview"

    # Nothing chosen yet: the printer default is Sunflower, and the earlier
    # jobs said so.
    if not style_logged(log, 0, "sunflower", "printer default", "Sunflower"):
        print("FAIL: style: the default jobs did not print with Sunflower",
              file=sys.stderr)
        failures += 1

    # A job can ask for another style itself: Pencil, what every release
    # before print-style printed with, and Newspaper.
    mark = log.stat().st_size
    pencil_job = submit_capture(ipp_port, current,
                                ("print-quality=4", "print-style=pencil"))
    if not style_logged(log, mark, "pencil", "job", "Atkinson"):
        print("FAIL: style: print-style=pencil on the job did not reach the "
              "driver", file=sys.stderr)
        failures += 1
    if not pencil_job or pencil_job == normal_job:
        print("FAIL: style: Pencil and Sunflower produced the same bytes",
              file=sys.stderr)
        failures += 1
    mark = log.stat().st_size
    newspaper_job = submit_capture(ipp_port, current,
                                   ("print-quality=4", "print-style=newspaper"))
    if not newspaper_job:
        print("FAIL: style: no Newspaper job captured", file=sys.stderr)
        return failures + 1
    if not style_logged(log, mark, "newspaper", "job", "AM45"):
        print("FAIL: style: print-style=newspaper on the job did not reach "
              "the driver", file=sys.stderr)
        failures += 1
    if newspaper_job in (normal_job, pencil_job):
        print("FAIL: style: Newspaper and another style produced the same "
              "bytes", file=sys.stderr)
        failures += 1

    # Store it as the printer default, the way the installer migrates an old
    # Newspaper-style install.
    subprocess.check_call(
        [str(APP), "modify", "-u", uri, "-o", "print-style-default=newspaper"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    mark = log.stat().st_size
    stored_job = submit_capture(ipp_port, current, ("print-quality=4",))
    if not style_logged(log, mark, "newspaper", "printer default", "AM45"):
        print("FAIL: style: modify did not change the printer default",
              file=sys.stderr)
        failures += 1
    elif stored_job != newspaper_job:
        print("FAIL: style: the stored default printed different bytes from "
              "the same style asked for by the job", file=sys.stderr)
        failures += 1

    # The default is PAPPL state: it must come back after a restart. Same
    # stop as the harness's own: PAPPL can take a while to honour SIGTERM,
    # and launchd's kickstart -k escalates to SIGKILL just the same.
    server = procs.pop()
    server.terminate()
    try:
        server.wait(timeout=5)
    except subprocess.TimeoutExpired:
        server.kill()
        server.wait(timeout=5)
    procs.append(start_server(work, ipp_port, env))
    if not wait_port(ipp_port):
        print("FAIL: style: server did not come back", file=sys.stderr)
        return failures + 1
    mark = log.stat().st_size
    submit_capture(ipp_port, current, ("print-quality=4",))
    if not style_logged(log, mark, "newspaper", "printer default", "AM45"):
        print("FAIL: style: the stored default was lost on restart",
              file=sys.stderr)
        failures += 1

    # The halftone cell: the default is the calibrated 4, so asking for it
    # changes nothing; another cell is another screen; and a cell out of range
    # is clamped to the nearest, never refused.
    mark = log.stat().st_size
    cell4 = submit_capture(ipp_port, current, ("print-quality=4", "halftone-cell=4"))
    cell6 = submit_capture(ipp_port, current, ("print-quality=4", "halftone-cell=6"))
    cell_big = submit_capture(ipp_port, current, ("print-quality=4", "halftone-cell=99"))
    tail = log.read_text(errors="replace")[mark:]
    if cell4 != stored_job:
        print("FAIL: cell: halftone-cell=4 is not the default screen",
              file=sys.stderr)
        failures += 1
    if cell6 == cell4:
        print("FAIL: cell: halftone-cell=6 printed the same bytes as 4",
              file=sys.stderr)
        failures += 1
    if "Halftone cell 6." not in tail or "Halftone cell 7." not in tail:
        print("FAIL: cell: the job's halftone-cell was not used, or 99 was not "
              "clamped to 7", file=sys.stderr)
        failures += 1
    if not cell_big:
        print("FAIL: cell: halftone-cell=99 printed nothing", file=sys.stderr)
        failures += 1

    # The other styles, each with its own size setting: asked for by the job,
    # they print their own pattern (Sunflower's, at its calibrated spacing,
    # is the default's); their calibrated size changes nothing, another size
    # is another pattern, and a size they don't have becomes the nearest one
    # they do.
    for style, screen, attribute, label, calibrated, other, nearest in (
            ("floyd-steinberg", "Floyd-Steinberg", "floyd-steinberg-dot",
             "Floyd-Steinberg dot", 1, 2, 3),
            ("bayer", "Bayer", "bayer-matrix", "Bayer matrix", 8, 4, 16),
            ("sunflower", "Sunflower", "sunflower-seed",
             "Sunflower seed spacing", 6, 10, 12)):
        mark = log.stat().st_size
        asked = ("print-quality=4", f"print-style={style}")
        plain = submit_capture(ipp_port, current, asked)
        same = submit_capture(ipp_port, current, asked + (f"{attribute}={calibrated}",))
        changed = submit_capture(ipp_port, current, asked + (f"{attribute}={other}",))
        big = submit_capture(ipp_port, current, asked + (f"{attribute}=99",))
        tail = log.read_text(errors="replace")[mark:]
        if not plain or not big:
            print(f"FAIL: {style}: a job printed nothing", file=sys.stderr)
            failures += 1
            continue
        if not style_logged(log, mark, style, "job", screen):
            print(f"FAIL: {style}: print-style={style} did not reach the driver",
                  file=sys.stderr)
            failures += 1
        others = [pencil_job, newspaper_job]
        if style != "sunflower":
            others.append(normal_job)
        elif plain != normal_job:
            print("FAIL: sunflower: did not print the default's bytes",
                  file=sys.stderr)
            failures += 1
        if plain in others:
            print(f"FAIL: {style}: printed the same bytes as another style",
                  file=sys.stderr)
            failures += 1
        if same != plain:
            print(f"FAIL: {style}: {attribute}={calibrated} is not its default",
                  file=sys.stderr)
            failures += 1
        if changed == plain:
            print(f"FAIL: {style}: {attribute}={other} printed the same bytes",
                  file=sys.stderr)
            failures += 1
        if f"{label} {other}." not in tail or f"{label} {nearest}." not in tail:
            print(f"FAIL: {style}: the job's {attribute} was not used, or 99 "
                  f"did not become {nearest}", file=sys.stderr)
            failures += 1

    if failures == 0:
        print("ok style: sunflower by default, pencil and newspaper per job, "
              "newspaper as a stored "
              "default, and after a restart; halftone cells 4, 6 and a "
              "clamped 99; Floyd-Steinberg dots, Bayer matrices and "
              "Sunflower seed spacings")
    return failures


def black_pixels(prn, work):
    """How many pixels a captured job paints black."""
    pbm = work / "count.pbm"
    subprocess.check_output([sys.executable, str(DECODE), str(prn), str(pbm)],
                            text=True)
    data = pbm.read_bytes()
    # Skip the P4 header: magic, width, height, each followed by whitespace.
    pos, fields = 2, 0
    while fields < 2:
        while data[pos:pos + 1].isspace():
            pos += 1
        while not data[pos:pos + 1].isspace():
            pos += 1
        fields += 1
    return sum(bin(b).count("1") for b in data[pos + 1:])


def check_settings(work, ipp_port):
    """toner-save-* picks ECONOMODE per mode; ink-* reshapes the toner."""
    failures = 0
    current = work / "current.prn"
    log = work / "server.log"
    uri = f"ipp://127.0.0.1:{ipp_port}/ipp/print/preview"

    def submit(*options):
        data = submit_capture(ipp_port, current, options)
        return data, data.decode("latin-1", "replace")

    # Per job: Normal without toner saving.
    _, text = submit("print-quality=4", "toner-save-normal=false")
    if "ECONOMODE = OFF" not in text:
        print("FAIL: settings: toner-save-normal=false still sent ECONOMODE ON",
              file=sys.stderr)
        failures += 1

    # As a stored default: Fine with toner saving.
    subprocess.check_call(
        [str(APP), "modify", "-u", uri, "-o", "toner-save-fine-default=true"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    _, text = submit("print-quality=5")
    if "ECONOMODE = ON" not in text:
        print("FAIL: settings: toner-save-fine-default=true did not reach "
              "the Fine job", file=sys.stderr)
        failures += 1

    # The ink levels, in tenths of a percent: a lower saturation point paints
    # less of the page black.
    baseline, _ = submit("print-quality=4")
    lighter, _ = submit("print-quality=4", "ink-mid-point=200",
                        "ink-saturation-point=400")
    (work / "baseline.prn").write_bytes(baseline)
    (work / "lighter.prn").write_bytes(lighter)
    full = black_pixels(work / "baseline.prn", work)
    less = black_pixels(work / "lighter.prn", work)
    if not less < 0.8 * full:
        print(f"FAIL: settings: ink-saturation-point=400 painted {less} black pixels "
              f"against {full} at the default", file=sys.stderr)
        failures += 1

    # A mid point at or above the saturation point cannot be drawn: the
    # driver says so and draws a straight line to the saturation point.
    subprocess.check_call(
        [str(APP), "modify", "-u", uri, "-o", "ink-mid-point-default=700",
         "-o", "ink-saturation-point-default=400"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    mark = log.stat().st_size
    submit("print-quality=4")
    tail = log.read_text(errors="replace")[mark:]
    if "Ink levels 70.0%/40.0% are not drawable" not in tail or \
            "using 20.0%/40.0%" not in tail:
        print("FAIL: settings: an undrawable ink curve was not replaced by a "
              "straight line", file=sys.stderr)
        failures += 1

    if failures == 0:
        print(f"ok settings: toner save per mode, per job and as a default; "
              f"ink-saturation-point=400 painted {less} of {full} black pixels; an "
              f"undrawable curve became a line")
    return failures


GET_DNS_SD_NAME = """{
  OPERATION Get-Printer-Attributes
  GROUP operation-attributes-tag
  ATTR charset attributes-charset utf-8
  ATTR naturalLanguage attributes-natural-language en
  ATTR uri printer-uri $uri
  ATTR keyword requested-attributes printer-dns-sd-name,printer-state-reasons
  STATUS successful-ok
}
"""


def dns_sd_name(work, ipp_port):
    """The printer's Bonjour name, "" when it announces none, None on error.

    Asks for printer-state-reasons too, which is what runs status_cb: the one
    place the driver names a printer, so every read also checks that it
    leaves the name alone.
    """
    test = work / "get-dns-sd-name.test"
    test.write_text(GET_DNS_SD_NAME)
    uri = f"ipp://127.0.0.1:{ipp_port}/ipp/print/preview"
    result = subprocess.run(["ipptool", "-tv", uri, str(test)],
                            capture_output=True, text=True)
    if result.returncode != 0:
        return None
    marker = "printer-dns-sd-name (nameWithoutLanguage) = "
    for line in result.stdout.splitlines():
        if marker in line:
            return line.split(marker, 1)[1]
    return ""


def check_airprint(work, ipp_port, env, procs):
    """The Bonjour name AirPrint shows: named once, then the user's to change.

    Set with `modify` (Set-Printer-Attributes, as the app does), "" turns
    AirPrint off, a name longer than DNS-SD allows is refused, the driver
    never puts its own name back over another, and off survives a restart.
    Restarts the server, so the caller's `procs` is updated.
    """
    if shutil.which("ipptool") is None:
        print("skip airprint: no ipptool to read printer-dns-sd-name")
        return 0
    failures = 0
    uri = f"ipp://127.0.0.1:{ipp_port}/ipp/print/preview"

    def rename(name):
        return subprocess.run(
            [str(APP), "modify", "-u", uri, "-o", f'printer-dns-sd-name="{name}"'],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode

    def settled():
        # status_cb runs at most every two seconds; wait one out, then read.
        time.sleep(2.5)
        return dns_sd_name(work, ipp_port)

    first = settled()
    # Another "Brother HL-2030" on the network, such as an installed driver,
    # makes PAPPL pick "Brother HL-2030 (...)".
    if not first or not first.startswith("Brother HL-2030"):
        print(f"FAIL: airprint: a new printer is announced as {first!r}, not "
              "Brother HL-2030", file=sys.stderr)
        failures += 1

    chosen = f"Sister test {os.getpid()}"
    rename(chosen)
    named = settled()
    if not named or not named.startswith(chosen):
        print(f"FAIL: airprint: renamed to {chosen!r} but announced as "
              f"{named!r}", file=sys.stderr)
        failures += 1

    rename("")
    if settled() != "":
        print("FAIL: airprint: an empty name did not stop the announcement, or "
              "the driver put a name back", file=sys.stderr)
        failures += 1
    if rename("x" * 64) == 0 or dns_sd_name(work, ipp_port) != "":
        print("FAIL: airprint: a 64-byte name was accepted", file=sys.stderr)
        failures += 1

    server = procs.pop()
    server.terminate()
    try:
        server.wait(timeout=5)
    except subprocess.TimeoutExpired:
        server.kill()
        server.wait(timeout=5)
    procs.append(start_server(work, ipp_port, env))
    if not wait_port(ipp_port):
        print("FAIL: airprint: server did not come back", file=sys.stderr)
        return failures + 1
    if settled() != "":
        print("FAIL: airprint: turned off, it came back on after a restart",
              file=sys.stderr)
        failures += 1

    rename(chosen)
    back = settled()
    if not back or not back.startswith(chosen):
        print(f"FAIL: airprint: turned back on as {back!r}", file=sys.stderr)
        failures += 1

    if failures == 0:
        print(f"ok airprint: announced as {first!r}, renamed, turned off "
              "through a restart, a 64-byte name refused, and back on")
    return failures


def main():
    failures = 0
    if not APP.is_file():
        print("FAIL: missing", APP, file=sys.stderr)
        return 1
    if not FIXTURE.is_file():
        print("FAIL: missing", FIXTURE, file=sys.stderr)
        return 1

    work = Path(tempfile.mkdtemp(prefix="sister-pappl-test-"))
    sink_port = free_port()
    ipp_port = free_port()
    stop_sink = threading.Event()
    procs = []

    def stop():
        stop_sink.set()
        for p in procs:
            p.terminate()
        for p in procs:
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()

    try:
        threading.Thread(
            target=sink_server,
            args=(sink_port, str(work / "current.prn"), stop_sink),
            daemon=True,
        ).start()
        if not wait_port(sink_port):
            print("FAIL: sink did not listen", file=sys.stderr)
            return 1

        env = os.environ.copy()
        env["XDG_CONFIG_HOME"] = str(work)
        procs.append(start_server(work, ipp_port, env))
        if not wait_port(ipp_port):
            print("FAIL: PAPPL server did not listen", file=sys.stderr)
            print((work / "server.log").read_text()[-2000:]
                  if (work / "server.log").is_file() else "")
            return 1

        subprocess.check_call(
            [
                str(APP),
                "add",
                "-u",
                f"ipp://127.0.0.1:{ipp_port}/",
                "-d",
                "preview",
                "-m",
                "sister-hl2030",
                "-v",
                f"socket://127.0.0.1:{sink_port}",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        cases = (
            ("draft", "3", "RESOLUTION = 300", "ECONOMODE = ON", False),
            ("normal", "4", "RESOLUTION = 600", "ECONOMODE = ON", False),
            ("high", "5", "RAS1200MODE = TRUE", "ECONOMODE = OFF", True),
        )
        current = work / "current.prn"
        widths = {}
        for name, pq, pjl_a, pjl_b, want_ras in cases:
            case_fail = 0
            data = submit_capture(ipp_port, current, (f"print-quality={pq}",))
            job = work / f"{name}.prn"
            if data:
                job.write_bytes(data)
            if not data:
                print(f"FAIL: {name}: no job captured", file=sys.stderr)
                failures += 1
                continue
            text = data.decode("latin-1", "replace")
            if pjl_a not in text:
                print(f"FAIL: {name}: missing {pjl_a!r}", file=sys.stderr)
                case_fail += 1
            if pjl_b not in text:
                print(f"FAIL: {name}: missing {pjl_b!r}", file=sys.stderr)
                case_fail += 1
            if want_ras and "RESOLUTION = 600" not in text:
                print(f"FAIL: {name}: HQ1200 still needs RESOLUTION 600",
                      file=sys.stderr)
                case_fail += 1
            if name != "high" and "RAS1200MODE = TRUE" in text:
                print(f"FAIL: {name}: RAS1200MODE should be off", file=sys.stderr)
                case_fail += 1
            _, mixed, width, rows = decode_stats(job)
            widths[name] = width
            if mixed < 20.0:
                print(
                    f"FAIL: {name}: mixed bytes {mixed:.1f}% (not dithered?)",
                    file=sys.stderr,
                )
                case_fail += 1
            failures += case_fail
            status = "ok" if case_fail == 0 else "see FAIL"
            print(
                f"{status} {name}: {width}x{rows} mixed={mixed:.1f}% "
                f"{pjl_a}; {pjl_b}"
            )
        if "draft" in widths and "normal" in widths:
            # 300 dpi is half of 600. Allow one pixel of rounding.
            if widths["draft"] * 2 < widths["normal"] - 8:
                print(
                    f"FAIL: draft width {widths['draft']} is not half of "
                    f"normal {widths['normal']}",
                    file=sys.stderr,
                )
                failures += 1
        if "high" in widths and "normal" in widths:
            # HQ1200 pixel grid is twice 600 dpi. A 600 dpi Fine page
            # prints at half size.
            if widths["high"] + 8 < 2 * widths["normal"]:
                print(
                    f"FAIL: high width {widths['high']} is not double "
                    f"normal {widths['normal']} (HQ1200 half-size bug)",
                    file=sys.stderr,
                )
                failures += 1
        high_job = work / "high.prn"
        if high_job.is_file():
            failures += check_hq1200_grid(high_job, work)
        normal_job = work / "normal.prn"
        if normal_job.is_file():
            failures += check_print_style(work, ipp_port, env, procs,
                                          normal_job.read_bytes())
            failures += check_settings(work, ipp_port)
            failures += check_airprint(work, ipp_port, env, procs)
    finally:
        stop()

    if failures:
        print(f"{failures} failure(s)", file=sys.stderr)
        log = work / "server.log"
        if log.is_file():
            print("--- server.log ---", file=sys.stderr)
            print(log.read_text()[-3000:], file=sys.stderr)
        return 1
    print("ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
