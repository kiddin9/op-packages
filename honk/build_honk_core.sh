#!/usr/bin/env bash
# Build honk-core for an OpenWrt arch/target triple.
#
#   ./honk/build_honk_core.sh [--if-needed] <arch|target_triple> [output_file] [source_dir]
#
# --if-needed reuses only a validated binary with matching source/build metadata.
set -euo pipefail

IF_NEEDED=0
while [ $# -gt 0 ]; do
  case "$1" in
    --if-needed) IF_NEEDED=1; shift ;;
    *) break ;;
  esac
done

TARGET_IN="${1:?usage: $0 [--if-needed] <arch|target_triple> [output_file] [source_dir]}"
OUT_FILE="${2:-}"
SRC_DIR="${3:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
. "$SCRIPT_DIR/../scripts/core_build.sh"

if [ -f "${HOME:-}/.cargo/env" ]; then
  . "${HOME:-}/.cargo/env"
fi
export PATH="${HOME:-}/.cargo/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"

case "$TARGET_IN" in
  x86_64|x86_64-unknown-linux-musl)
    RUST_TARGET=x86_64-unknown-linux-musl
    ZIG_TARGET=x86_64-linux-musl
    ;;
  aarch64|aarch64_generic|aarch64-unknown-linux-musl)
    RUST_TARGET=aarch64-unknown-linux-musl
    ZIG_TARGET=aarch64-linux-musl
    ;;
  *)
    echo "ERROR: unsupported arch: $TARGET_IN" >&2
    exit 1
    ;;
esac

OUT_FILE="${OUT_FILE:-$SCRIPT_DIR/files/honk-core.bin}"
case "$OUT_FILE" in
  /*) ;;
  *) OUT_FILE="$PWD/$OUT_FILE" ;;
esac

MAKEFILE="${HONK_MAKEFILE:-$SCRIPT_DIR/Makefile}"
[ -f "$MAKEFILE" ] || { echo "ERROR: Makefile not found: $MAKEFILE" >&2; exit 1; }
HONK_SRC_URL="$(sed -n 's/^[[:space:]]*HONK_SRC_URL:=//p' "$MAKEFILE" | head -n 1)"
HONK_SRC_VERSION="$(sed -n 's/^[[:space:]]*HONK_SRC_VERSION:=//p' "$MAKEFILE" | head -n 1)"
[ -n "$HONK_SRC_URL" ] && [ -n "$HONK_SRC_VERSION" ] || { echo "ERROR: missing honk source metadata" >&2; exit 1; }
case "$RUST_TARGET" in x86_64-*) ELF_EXPECT=x86-64 ;; aarch64-*) ELF_EXPECT="ARM aarch64" ;; esac

# Hash the recipe so flag changes invalidate cached binaries.
BUILD_METADATA="$(printf '%s\n' 'format=2' 'core=honk' \
  "source_url=$HONK_SRC_URL" "revision=$HONK_SRC_VERSION" \
  "target=$RUST_TARGET" "recipe=$(core_recipe_hash "${BASH_SOURCE[0]}")" \
  "toolchain_recipe=$(sha256sum "$SCRIPT_DIR/honk_toolchain.sh" | cut -d' ' -f1)" \
  "RUSTFLAGS=${RUSTFLAGS:-}" "CARGO_ENCODED_RUSTFLAGS=${CARGO_ENCODED_RUSTFLAGS:-}")"

if [ "$IF_NEEDED" = 1 ] && core_cached "$OUT_FILE" "$BUILD_METADATA" "$ELF_EXPECT"; then
  echo "==> honk is up to date: $OUT_FILE"
  exit 0
fi

if [ -z "$SRC_DIR" ]; then
  SRC_DIR="$(core_checkout "$SCRIPT_DIR/honk-src" "$HONK_SRC_URL" "$HONK_SRC_VERSION")"
fi

SRC_DIR="$(cd "$SRC_DIR" && pwd)"
[ "$(git -C "$SRC_DIR" rev-parse HEAD)" = "$HONK_SRC_VERSION" ] || {
  echo "ERROR: source checkout does not match pinned revision" >&2; exit 1;
}
echo "==> Source: $SRC_DIR"
echo "==> Target: $RUST_TARGET (zig: $ZIG_TARGET)"

command -v cargo >/dev/null 2>&1 || { echo "ERROR: cargo not found in PATH" >&2; exit 1; }
command -v zig >/dev/null 2>&1 || { echo "ERROR: zig not found in PATH" >&2; exit 1; }
if ! command -v cargo-zigbuild >/dev/null 2>&1; then
  echo "==> Installing cargo-zigbuild"
  cargo install --locked cargo-zigbuild
fi
command -v bpf-linker >/dev/null 2>&1 || { echo "ERROR: bpf-linker not found in PATH" >&2; exit 1; }

echo "==> zig $(zig version)"

# bpf-linker 0.11.0 reports 0.0.0; CI verifies the tarball by sha256.
echo "==> $(bpf-linker --version 2>/dev/null | head -n 1)"

cd "$SRC_DIR"
EBPF_CHANNEL=$(sed -n 's/^channel[[:space:]]*=[[:space:]]*"\(.*\)"/\1/p' crates/honk-ebpf/rust-toolchain.toml 2>/dev/null | head -n 1)
EBPF_CHANNEL="${EBPF_CHANNEL:-nightly}"

if command -v rustup >/dev/null 2>&1; then
  rustup target add "$RUST_TARGET"
  rustup toolchain install "$EBPF_CHANNEL" --component rust-src,llvm-tools
fi

echo "==> Building honk-ebpf object..."
(
  cd crates/honk-ebpf
  cargo "+${EBPF_CHANNEL}" build --release -Zbuild-std=core --target bpfel-unknown-none
)

EBPF_OBJ="crates/honk-ebpf/target/bpfel-unknown-none/release/honk-ebpf"
[ -f "$EBPF_OBJ" ] || { echo "ERROR: eBPF object not found at $EBPF_OBJ" >&2; exit 1; }
if command -v readelf >/dev/null 2>&1; then
  readelf -S "$EBPF_OBJ" | grep -q '\.BTF' || { echo "ERROR: $EBPF_OBJ has no .BTF section" >&2; exit 1; }
fi

# bindgen needs the target's headers, not the host's.
BINDGEN_EXTRA_CLANG_ARGS="$(
  zig cc -target "$ZIG_TARGET" -E -x c /dev/null -v 2>&1 |
    tr ' ' '\n' |
    awk '/^-triple$/ { getline; printf "--target=%s ", $0 }
         /^-isystem$/ { getline; printf "-isystem %s ", $0 }
         /^-D$/ { getline; if ($0 != "_DEBUG") printf "-D%s ", $0 }'
)"

export BINDGEN_EXTRA_CLANG_ARGS

# Inherited target linkers override cargo-zigbuild and break musl CRT linking.
unset "CARGO_TARGET_$(printf '%s' "$RUST_TARGET" | tr 'a-z-' 'A-Z_')_LINKER"

# Keep CI tag refs from overriding the short commit hash via build.rs.
unset GITHUB_REF

echo "==> Building honk-core for $RUST_TARGET..."
cargo zigbuild --release --locked \
  -p honk-core \
  --no-default-features \
  --features ebpf,rprx,clash-api,native-api,jemalloc \
  --target "$RUST_TARGET"

BUILT_BIN="$SRC_DIR/target/$RUST_TARGET/release/honk-core"
[ -f "$BUILT_BIN" ] || { echo "ERROR: expected output not found at $BUILT_BIN" >&2; exit 1; }

core_stage "$OUT_FILE"
cp -f "$BUILT_BIN" "$TMP_BIN"
core_publish "$OUT_FILE" "$BUILD_METADATA" "$ELF_EXPECT"
