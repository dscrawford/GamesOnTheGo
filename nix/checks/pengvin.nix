# PengVIn's package and what its setup would make, as the variant points it at
# them: the patched RADV (loads, carries the patch), FSR and Ray Regeneration
# as setup's own checks accept them, and the launcher built. Nothing runs
# pengvin: it needs AVX2, which a builder may lack.
{ pkgs, packages }:
let
  inherit (packages) pengvin;
  env = packages."env-xboxseries-world_grand_theft_auto_vi-pengvin";
  icd = "${pengvin.radv}/share/vulkan/icd.d/radeon_icd.x86_64.json";
  setup = "${pengvin.src}/apps/pengvin/src/setup";
  # Upstream's glibc, which both were linked against.
  ldd = "${pengvin.radv.stdenv.cc.libc.bin}/bin/ldd";
in
pkgs.runCommand "check-pengvin"
  {
    nativeBuildInputs = with pkgs; [
      jq
      binutils
      gnugrep
      python3
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    [ -x ${pengvin}/bin/pengvin ] || fail "no bin/pengvin"

    lib=$(jq -r .ICD.library_path ${icd})
    [[ "$lib" == ${pengvin.radv}/lib/* && -f "$lib" ]] || fail "the ICD names $lib"
    ! ${ldd} "$lib" | grep -q "not found" || fail "RADV: $(${ldd} "$lib" | grep 'not found')"
    nm -D --defined-only "$lib" | grep -qw vk_icdGetInstanceProcAddr || fail "RADV is no ICD"
    # An entry point only the patch adds (VK_PENGVIN).
    grep -qa vkCmdSetQuadMaskPENGVIN "$lib" || fail "RADV without PengVIn's patch"

    # What Sdk::fsr4 and rr::installed verify: the pinned digests, the stamp.
    for f in ${pengvin.deps}/fsr4/*.dll; do
      sum=$(sha256sum "$f" | cut -d' ' -f1)
      grep -q "$sum" ${setup}/sdk.rs || fail "$f is not a digest setup pins"
    done
    sum=$(sha256sum ${pengvin.deps}/rr/amd_fidelityfx_denoiser_dx12.dll | cut -d' ' -f1)
    grep -q "$sum" ${pengvin.src}/crates/pengvin-gpu/src/external/rr.rs || fail "the denoiser DLL is not the pinned one"
    [ "$(cat ${pengvin.deps}/rr/ray-regeneration.source)" = "$(python3 ${../../pkgs/pengvin/rr-stamp.py} ${setup}/rr.rs)" ] ||
      fail "the rr stamp"
    [ -f ${pengvin.deps}/rr/license.md ] || fail "rr license.md"
    ! ${ldd} ${pengvin.deps}/rr/libpengvin_rr.so | grep -q "not found" || fail "libpengvin_rr.so does not load"

    # The launcher (shellchecked in its build) starts this pengvin on this RADV.
    grep -qF ${icd} ${env.launcher}/bin/gotg-play || fail "the launcher does not name our RADV"
    grep -qF ${pengvin}/bin/pengvin ${env.launcher}/bin/gotg-play || fail "the launcher does not run our pengvin"
    touch $out
  ''
