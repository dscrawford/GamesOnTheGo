"""The Steam Controller over WebHID: its reports as a standard pad, and the pad joining getGamepads."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent.parent
STATIC = ROOT / "src/gotg/service/static"

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")

# A state report's bytes after its id, as SDL's TritonMTUNoQuat_t lays them out.
REPORT = """
const report = ({ bits = 0, lt = 0, rt = 0, lx = 0, ly = 0, rx = 0, ry = 0 } = {}) => {
  const v = new DataView(new ArrayBuffer(49));
  v.setUint32(1, bits, true);
  [lt, rt, lx, ly, rx, ry].forEach((x, i) => v.setInt16(5 + 2 * i, x, true));
  return v;
};
const pressed = (s) => s.buttons.flatMap((b, i) => (b.pressed ? [i] : []));
"""


def js(body: str, module: str = "js/steampad.js"):
    head = f"import * as s from {json.dumps(str(STATIC / module))};{REPORT}"
    script = f"{head}console.log(JSON.stringify(await ({body})));"
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


def test_buttons_land_where_the_standard_mapping_puts_them():
    # A, B, X, Y, L, R, Menu, View, L3, R3, D-pad up/down/left/right, Steam.
    bits = [0x1, 0x2, 0x4, 0x8, 0x80000, 0x200, 0x4000, 0x40, 0x8000, 0x20, 0x2000, 0x400, 0x1000, 0x800, 0x10000]
    where = [0, 1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 14, 15, 16]
    for bit, index in zip(bits, where, strict=True):
        assert js(f"pressed(s.decode(0x42, report({{ bits: {bit} }})))") == [index], hex(bit)
    assert js("s.decode(0x42, report()).buttons.length") == 17


def test_every_state_report_reads_the_same():
    for report_id in (0x42, 0x45, 0x47):
        assert js(f"pressed(s.decode({report_id}, report({{ bits: 1 }})))") == [0]


def test_triggers_are_analog_and_press_past_a_threshold_or_on_the_click():
    state = js("s.decode(0x42, report({ lt: 32767, rt: 1000 }))")
    assert state["buttons"][6] == {"pressed": True, "touched": True, "value": 1}
    assert state["buttons"][7]["pressed"] is False
    assert 0 < state["buttons"][7]["value"] < 0.12
    assert js("pressed(s.decode(0x42, report({ bits: 0x800000 })))") == [7]


def test_sticks_point_down_the_way_a_browser_does():
    axes = js("s.decode(0x42, report({ lx: -32768, ly: 32767, rx: 16384, ry: -16384 })).axes")
    assert axes[0] == -1
    assert axes[1] == pytest.approx(-1, abs=1e-4)  # pushed up
    assert axes[2] == 0.5
    assert axes[3] == 0.5  # pushed down


def test_a_receiver_says_when_a_controller_comes_and_goes():
    one = "new DataView(new Uint8Array([{}]).buffer)"
    assert js(f"s.decode(0x79, {one.format(2)})") == {"kind": "here"}
    assert js(f"s.decode(0x46, {one.format(1)})") == {"kind": "gone"}
    assert js(f"s.decode(0x79, {one.format(0)})") is None
    # Battery, a short state, anything else: nothing a pad shows.
    assert js("s.decode(0x43, report())") is None
    assert js("s.decode(0x42, new DataView(new ArrayBuffer(10)))") is None


def test_lizard_off_is_sdls_settings_report():
    data = js("Array.from(s.lizardOff())")
    assert len(data) == 63
    assert data[:5] == [0x87, 3, 9, 0, 0]
    assert set(data[5:]) == {0}


def test_steam_pads_keep_small_indices_out_of_the_native_ones():
    assert js("[...s.places([0], ['a', 'b'])]") == [["a", 1], ["b", 2]]
    # Kept while free; moved when a native pad arrives on it.
    assert js("[...s.places([0], ['a', 'b'], new Map([['a', 3], ['b', 1]]))]") == [["a", 3], ["b", 1]]
    assert js("[...s.places([0, 1], ['b'], new Map([['b', 1]]))]") == [["b", 2]]
    pads = js("s.merged([{ index: 0 }, null], [{ index: 1 }, { index: 3 }])")
    assert pads == [{"index": 0}, {"index": 1}, None, {"index": 3}]


FAKE = """
const device = (productId) => {
  const t = new EventTarget();
  t.vendorId = 0x28de; t.productId = productId; t.opened = false; t.sent = [];
  t.open = async () => { t.opened = true; };
  t.sendFeatureReport = async (id, data) => { t.sent.push([id, data[0]]); };
  t.send = (reportId, data) => {
    const e = new Event("inputreport"); e.reportId = reportId; e.data = data; t.dispatchEvent(e);
  };
  return t;
};
const hid = new EventTarget();
const puck = device(0x1304);
hid.getDevices = async () => [puck];
hid.requestDevice = async () => [puck];
const win = new EventTarget();
const seen = [];
for (const type of ["gamepadconnected", "gamepaddisconnected"]) {
  win.addEventListener(type, (e) => seen.push([type, e.gamepad.index, e.gamepad.mapping]));
}
const nav = { hid, getGamepads: () => [{ index: 0, mapping: "standard", id: "Xbox" }, null, null, null] };
const steam = s.install({ nav, win, now: () => 5, every: () => 1, cancel: () => {} });
const tick = () => new Promise((r) => setTimeout(r, 0));
"""


def flow(body: str):
    return js(f"(async () => {{ {FAKE} await steam.ready; {body} }})()", module="js/steamhid.js")


def test_a_granted_controller_is_a_pad_once_it_reports():
    out = flow("""
      const before = nav.getGamepads().filter(Boolean).length;
      puck.send(0x42, report({ bits: 1 }));
      await tick();
      const pads = nav.getGamepads().filter(Boolean);
      return { before, granted: steam.granted(), opened: puck.opened, sent: puck.sent, seen,
               steam: pads[1].id, a: pads[1].buttons[0].pressed, ts: pads[1].timestamp };
    """)
    assert out["before"] == 1
    assert out["granted"] and out["opened"]
    # Lizard mode off as soon as it is live.
    assert out["sent"] == [[1, 0x87]]
    assert out["seen"] == [["gamepadconnected", 1, "standard"]]
    assert "Vendor: 28de Product: 1304" in out["steam"]
    assert out["a"] is True and out["ts"] == 5


def test_a_controller_switched_off_or_unplugged_leaves():
    out = flow("""
      puck.send(0x79, new DataView(new Uint8Array([2]).buffer));
      await tick();
      const idle = nav.getGamepads()[1].buttons.some((b) => b.pressed);
      puck.send(0x79, new DataView(new Uint8Array([1]).buffer));
      await tick();
      const off = nav.getGamepads().filter(Boolean).length;
      puck.send(0x42, report());
      await tick();
      const e = new Event("disconnect"); e.device = puck; hid.dispatchEvent(e);
      await tick();
      return { idle, off, seen, granted: steam.granted(), left: nav.getGamepads().filter(Boolean).length };
    """)
    assert out["idle"] is False
    assert out["off"] == 1
    assert out["seen"] == [
        ["gamepadconnected", 1, "standard"],
        ["gamepaddisconnected", 1, "standard"],
        ["gamepadconnected", 1, "standard"],
        ["gamepaddisconnected", 1, "standard"],
    ]
    assert out["granted"] is False and out["left"] == 1


def test_installing_twice_wraps_once():
    assert flow("return s.install({ nav, win }) === steam;") is True


def test_no_webhid_no_shim():
    assert js("s.install({ nav: { getGamepads: () => [] }, win: new EventTarget() })", module="js/steamhid.js") is None
