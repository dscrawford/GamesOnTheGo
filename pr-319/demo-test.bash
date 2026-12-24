@test "demo" {
  prep_self_update
  mkdir -p "$TEST_TMP/store/mupen64-old"
  printf '%s\n' "$TEST_TMP/store/mupen64-old" >"$TEST_TMP/store/zelda-v1.refs"
  root_for n64.usa.zelda zelda-v1
  {
  for v in 2 3 4; do
    roots_want n64.usa.zelda "zelda-v$v"
    echo "\$ gotg update        # game moves to zelda-v$v"
    gotg update
    grep -E "up to date|deleted|could not|nothing" <<<"$stderr" | grep -v "gotg\(-ui\)\?: up to date" | sed 's/^/  /'
    echo "  store: $(cd "$TEST_TMP/store" && ls -d zelda-v* mupen64* was-* 2>/dev/null | tr '\n' ' ')"
    [[ ! -f "$GOTG_STATE_DIR/prev/index.tsv" ]] || echo "  kept as the way back: $(awk -F'\t' '$1 ~ /^games/ {n=split($2,a,"/"); print a[n]}' "$GOTG_STATE_DIR/prev/index.tsv")"
  done
  } >"$DEMO_OUT"
}
