"""Browser save attrs seeding /played, and a forged non-ASCII stream ticket."""
from gotg.played import game_of_attr
from gotg.service import stream_play_page as play

for a in ["env-gba-usa_metroid_fusion", "env-web-gba-usa_metroid_fusion", "env-web-gba-usa_pokemon_emerald-randomizer"]:
    print(f"{a:<44} -> {game_of_attr(a)}")
try:
    r = play.verify(play.ticket_key("k"), "abc.éé", "POST", "webrtc", play.body_hash(b""), 0)
    print(f"verify(ticket='abc.éé') -> {r}  (403)")
except Exception as e:
    print(f"verify(ticket='abc.éé') -> {type(e).__name__}: {e}  (thread dies)")
