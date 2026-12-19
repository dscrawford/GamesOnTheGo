"""A game another machine installs for this picker: what the chip says as it goes."""

from __future__ import annotations

from gotg_ui import stream_install
from gotg_ui.stream_install import QUIET_SECONDS, HostInstall

ID = "0123456789abcdef"


def asked(now=0.0):
    return HostInstall("desktop", "n64/usa.zelda", "Zelda").posted(ID, now)


def test_posted_then_claimed_with_progress_then_ready():
    one = asked()
    assert one.words(0) == "desktop: asking to install Zelda"
    two = one.heard({"state": "claimed", "reason": "downloading 45% · 1.2 GB of 2.6 GB"}, 5)
    assert two.words(5) == "desktop: installing Zelda · downloading 45% · 1.2 GB of 2.6 GB"
    assert two.progress == "downloading 45%"
    three = two.heard({"state": "ended", "reason": "installed on desktop"}, 9)
    assert (three.running, three.words(9)) == (False, "Zelda is ready on desktop")


def test_a_refusal_says_the_hosts_reason():
    said = asked().heard({"state": "refused", "reason": "desktop does not install on request yet"}, 3)
    assert said.words(3) == "desktop did not install Zelda: desktop does not install on request yet"


def test_a_request_that_never_got_posted_is_refused_at_once():
    said = HostInstall("desktop", "n64/usa.zelda", "Zelda").posted(None, 1)
    assert not said.running
    assert said.words(1) == "desktop did not install Zelda: the request did not reach the GOTG service"


def test_only_a_change_restarts_the_quiet_clock():
    one = asked().heard({"state": "claimed", "reason": "building the emulator · 3 of 12"}, 10)
    assert one.heard({"state": "claimed", "reason": "building the emulator · 3 of 12"}, 500) is one
    assert one.heard(None, 500) is one
    assert one.heard({"state": "nonsense"}, 500) is one
    assert not one.stale(10 + QUIET_SECONDS)
    assert one.words(11 + QUIET_SECONDS) == "desktop stopped answering about Zelda"


def test_after_the_end_nothing_more_is_heard():
    done = asked().heard({"state": "ended", "reason": "installed on desktop"}, 2)
    assert done.heard({"state": "claimed", "reason": "late"}, 3) is done
    assert not done.stale(10 * QUIET_SECONDS)


def test_post_and_read_go_through_the_client(monkeypatch):
    calls = []

    def ask(argv, timeout):
        calls.append(argv)
        return f"{ID}\n" if argv[2] != "--state" else '{"state": "claimed", "reason": "r"}'

    monkeypatch.setattr(stream_install.client, "ask", ask)
    assert stream_install.post("desktop", "n64/usa.zelda", "mod") == ID
    assert stream_install.read(ID) == {"state": "claimed", "reason": "r"}
    assert calls == [
        ["stream", "request", "desktop", "n64/usa.zelda", "mod", "--install"],
        ["stream", "request", "--state", ID],
    ]


def test_a_client_that_says_nothing_or_garbage_is_no_answer(monkeypatch):
    monkeypatch.setattr(stream_install.client, "ask", lambda argv, timeout: "garbage")
    assert stream_install.post("desktop", "n64/usa.zelda", None) is None
    assert stream_install.read(ID) is None


def test_begun_on_a_machine_up_for_hours_is_asking_not_stale_and_follows_to_ready():
    now = 10_000.0
    one = HostInstall.begun("desktop", "n64/usa.snowboard_kids", "Snowboard Kids", now)
    # The post still in flight: nothing polled yet, nothing over.
    assert one.going(now + 1) and not one.stale(now + 1)
    assert not one.due(now + 5, 0.0)
    assert one.words(now + 1) == "desktop: asking to install Snowboard Kids"
    two = one.landed(ID, now + 1)
    assert two.due(now + 3, 0.0) and not two.due(now + 2, now + 1.5)
    three = two.landed({"state": "claimed", "reason": "downloading 0% · 0 B of 4.6 MB"}, now + 3)
    assert three.words(now + 3) == "desktop: installing Snowboard Kids · downloading 0% · 0 B of 4.6 MB"
    four = three.landed({"state": "ended", "reason": "installed on desktop"}, now + 6)
    assert not four.going(now + 6)
    assert four.words(now + 6) == "Snowboard Kids is ready on desktop"


def test_a_failed_read_or_post_lands_as_nothing_heard_or_refused():
    now = 10_000.0
    one = HostInstall.begun("desktop", "n64/usa.snowboard_kids", "Snowboard Kids", now)
    assert one.landed(None, now + 1).state == "refused"
    two = one.landed(ID, now + 1)
    assert two.landed(None, now + 2) is two
