#!/usr/bin/env python3
"""
gen_ib_superset_config.py - Generate the single-anchor superset .config for
building a standalone OpenWrt ImageBuilder (an7581 or an7583).
"""
import argparse
import glob
import os
import re
from typing import Dict, List, Set, Tuple


ANCHOR_DEVICE = {
    "an7581": "nokia_xg-040g-md-ubi",
    "an7583": "nokia_xg-040g-mf-ubi",
}

OPTIONAL_COMMON_PKGS = [
    "curl",
    "nano",
    "luci-app-upnp",
    "kmod-regulator-userspace-consumer",
    "tar",
    "xz-utils",
    "xz",
    "coreutils-stty",
    "script-utils",
    "printer-support",
    "kmod-usb-printer",
    "luci-compat",
    "luci-lua-runtime",
    "kmod-crypto-ecdh",
    "kmod-crypto-gcm",
    "kmod-crypto-ccm",
    "kmod-crypto-ctr",
    "kmod-crypto-cbc",
    "kmod-crypto-xts",
    "kmod-crypto-seqiv",
    "kmod-crypto-echainiv",
    "kmod-crypto-authenc",
    "kmod-crypto-des",
    "kmod-crypto-md5",
    "kmod-crypto-sha256",
    "kmod-crypto-sha512",
    "kmod-crypto-hmac",
    "kmod-crypto-rng",
    "kmod-crypto-user",
    "kmod-cryptodev",
    "libopenssl-devcrypto",
    "libstd-rust",
]

# Conflicting or FTTR-platform-locked packages must not be promoted to =y globally.
# Detached into a13030459401/OpenWrt-AN758X-pkgs (built separately as APK & IPK).
DETACHED_PKGS = {
    "luci-theme-vantage",
    "luci-i18n-vantage-theme-zh-cn",
    "luci-app-store",
    "luci-lib-taskd",
    "luci-lib-xterm",
    "taskd",
    "p910nd",
    "luci-app-usb-printer",
    "luci-i18n-usb-printer-zh-cn",
    "ttyd",
    "luci-app-ttyd",
    "luci-i18n-ttyd-zh-cn",
    "luci-app-passwall",
    "luci-i18n-passwall-zh-cn",
    "luci-app-passwall2",
    "luci-i18n-passwall2-zh-cn",
    "luci-app-openclash",
    "npc",
    "luci-app-npc",
    "luci-i18n-npc-zh-cn",
    "chinadns-ng",
    "v2ray-geoip",
    "v2ray-geosite",
    "geoview",
    "tcping",
    "xray-core",
    "sing-box",
    "dns2socks",
    "microsocks",
}

FORCE_MODULE_ONLY = {
    "kmod-h3c-fmcs",
    "h3c-fmcs-firmware",
    "kmod-fiberhome-fsl",
    "luci-app-fttr",
    "luci-i18n-fttr-zh-cn",
    "airoha-en7581-npu-firmware",
    "airoha-en7581-mt7996-npu-firmware",
}


def load_packageinfo(path: str) -> Set[str]:
    pkgs: Set[str] = set()
    if not os.path.isfile(path):
        return pkgs
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            if line.startswith("Package:"):
                name = line.split(":", 1)[1].strip()
                if name:
                    pkgs.add(name)
    return pkgs


def load_target_profile_packages(path: str, soc: str) -> Set[str]:
    pkgs: Set[str] = set()
    if not os.path.isfile(path):
        return pkgs
    in_soc = False
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        for raw in f:
            line = raw.strip()
            if line.startswith("Target:"):
                sub = line.split(":", 1)[1].strip()
                in_soc = sub == f"airoha/{soc}"
            elif in_soc and line.startswith("Target-Profile-Packages:"):
                raw_pkgs = line.split(":", 1)[1].strip()
                for tok in raw_pkgs.split():
                    if tok.startswith("-"):
                        continue
                    pkg = tok.split(":", 1)[0].strip()
                    if pkg:
                        pkgs.add(pkg)
    return pkgs


def detect_cfg_soc(cfg_path: str) -> str:
    with open(cfg_path, "r", encoding="utf-8", errors="ignore") as f:
        text = f.read()
    if re.search(r"^CONFIG_TARGET_airoha_an7583=y\b", text, re.M):
        return "an7583"
    if re.search(r"^CONFIG_TARGET_DEVICE_airoha_an7583_DEVICE_", text, re.M):
        return "an7583"
    return "an7581"


def collect_cfg_packages(cfg_path: str) -> Tuple[Dict[str, str], Set[str]]:
    pkg_states: Dict[str, str] = {}
    other_yes: Set[str] = set()
    with open(cfg_path, "r", encoding="utf-8", errors="ignore") as f:
        for raw in f:
            s = raw.strip()
            if not s or s.startswith("#"):
                continue
            code = s.split("#", 1)[0].strip()
            if not code:
                continue
            if code.startswith("CONFIG_PACKAGE_"):
                name, _, val = code[len("CONFIG_PACKAGE_") :].partition("=")
                if val in ("y", "m", "n"):
                    pkg_states[name] = val
            elif code.endswith("=y"):
                key = code.split("=", 1)[0]
                other_yes.add(key)
    return pkg_states, other_yes


def build_superset(soc: str, configs_dir: str, openwrt_dir: str) -> List[str]:
    base_cfg = os.path.join(configs_dir, f"{soc}.config")
    if not os.path.isfile(base_cfg):
        raise FileNotFoundError(f"Base config not found: {base_cfg}")

    valid_pkgs = load_packageinfo(os.path.join(openwrt_dir, "tmp", ".packageinfo"))
    target_pkgs = load_target_profile_packages(
        os.path.join(openwrt_dir, "tmp", ".targetinfo"), soc
    )

    base_states, _ = collect_cfg_packages(base_cfg)
    base_yes = {k for k, v in base_states.items() if v == "y"}

    union_pkgs: Set[str] = set()
    for cfg in sorted(glob.glob(os.path.join(configs_dir, "*.config"))):
        if detect_cfg_soc(cfg) != soc:
            continue
        states, _ = collect_cfg_packages(cfg)
        union_pkgs.update(k for k, v in states.items() if v in ("y", "m"))

    anchor = ANCHOR_DEVICE[soc]

    # Collect bootloaders for all devices on this SoC so ImageBuilder artifact rules succeed.
    boot_pkgs_y = {
        p
        for p in valid_pkgs
        if p.startswith(f"trusted-firmware-a-{soc}-")
        or p.startswith(f"u-boot-{soc}_")
        or p.startswith(f"u-boot-{soc}-")
    }

    # Build comprehensive candidate set of extra module packages.
    all_candidates = (
        union_pkgs
        | target_pkgs
        | set(OPTIONAL_COMMON_PKGS)
        | ({"kmod-h3c-fmcs", "h3c-fmcs-firmware", "kmod-fiberhome-fsl", "openwrt-fttr", "luci-app-fttr"} if soc == "an7581" else set())
    ) - DETACHED_PKGS

    if valid_pkgs:
        all_candidates &= valid_pkgs

    # Add zh-cn i18n packages for every selected or candidate luci component present in .packageinfo.
    luci_bases: Set[str] = set()
    for p in base_yes | all_candidates:
        m = re.match(r"^luci-(?:app|theme|mod|proto)-(.+)$", p)
        if m:
            luci_bases.add(m.group(1))
    i18n_candidates = {f"luci-i18n-{b}-zh-cn" for b in luci_bases}
    if valid_pkgs:
        i18n_candidates &= valid_pkgs
    all_candidates |= (i18n_candidates - DETACHED_PKGS)

    # Determine keys explicitly managed in appended section so old base lines do not collide.
    managed_pkg_keys: Set[str] = set(boot_pkgs_y) | FORCE_MODULE_ONLY | DETACHED_PKGS
    extra_modules = sorted((all_candidates - base_yes) | (all_candidates & FORCE_MODULE_ONLY))
    managed_pkg_keys.update(extra_modules)
    if soc == "an7581":
        managed_pkg_keys.add("openwrt-fttr")

    strip_prefixes = (
        "CONFIG_TARGET_DEVICE_",
        "CONFIG_TARGET_MULTI_PROFILE=",
        "# CONFIG_TARGET_MULTI_PROFILE is not set",
        "CONFIG_TARGET_PER_DEVICE_ROOTFS=",
        "# CONFIG_TARGET_PER_DEVICE_ROOTFS is not set",
        "CONFIG_TARGET_ROOTFS_INITRAMFS=",
        "# CONFIG_TARGET_ROOTFS_INITRAMFS is not set",
        "CONFIG_IB=",
        "# CONFIG_IB is not set",
        "CONFIG_IB_STANDALONE=",
        "# CONFIG_IB_STANDALONE is not set",
        "CONFIG_FTTR_PLATFORM_",
        "# CONFIG_FTTR_PLATFORM_",
        "CONFIG_RUST_TOOLCHAIN",
        "# CONFIG_RUST_TOOLCHAIN",
        "CONFIG_USE_RUST_",
        "# CONFIG_USE_RUST_",
        "CONFIG_KERNEL_RUST",
        "# CONFIG_KERNEL_RUST",
        "CONFIG_BUILD_BINDGEN",
        "# CONFIG_BUILD_BINDGEN",
        "CONFIG_BUILD_CBINDGEN",
        "# CONFIG_BUILD_CBINDGEN",
        "CONFIG_BUILD_CORROSION",
        "# CONFIG_BUILD_CORROSION",
    )

    out_lines: List[str] = []
    with open(base_cfg, "r", encoding="utf-8", errors="ignore") as f:
        for raw in f:
            line = raw.rstrip("\r\n")
            s = line.strip()
            if s.startswith(strip_prefixes):
                continue
            m = re.match(r"^(?:#\s*)?CONFIG_PACKAGE_([A-Za-z0-9._+-]+)(?:=|\s+is\s+not\s+set\b)", s)
            if m and m.group(1) in managed_pkg_keys:
                continue
            out_lines.append(line)

    out_lines.extend(
        [
            "",
            "# === ImageBuilder Superset Overrides ===",
            "CONFIG_TARGET_MULTI_PROFILE=y",
            "# CONFIG_TARGET_PER_DEVICE_ROOTFS is not set",
            "# CONFIG_TARGET_ROOTFS_INITRAMFS is not set",
            "CONFIG_IB=y",
            "CONFIG_IB_STANDALONE=y",
            f"CONFIG_TARGET_DEVICE_airoha_{soc}_DEVICE_{anchor}=y",
            f'CONFIG_TARGET_DEVICE_PACKAGES_airoha_{soc}_DEVICE_{anchor}=""',
        ]
    )

    if os.path.isfile(os.path.join(openwrt_dir, "include", "rust-package.mk")) and not os.path.isfile(
        os.path.join(openwrt_dir, "feeds", "packages", "lang", "rust", "Makefile")
    ):
        out_lines.extend(
            [
                "",
                "# === OpenWrt In-Tree Prebuilt Rust Toolchain ===",
                "CONFIG_DEVEL=y",
                "CONFIG_RUST_TOOLCHAINOPTS=y",
                "CONFIG_RUST_TOOLCHAIN_PREBUILT=y",
                "CONFIG_USE_RUST_PREBUILT=y",
                "CONFIG_USE_RUST_TOOLCHAIN=y",
                "# CONFIG_KERNEL_RUST is not set",
                "# CONFIG_BUILD_BINDGEN is not set",
                "# CONFIG_BUILD_CBINDGEN is not set",
                "# CONFIG_BUILD_CORROSION is not set",
            ]
        )

    if soc == "an7581":
        out_lines.extend(
            [
                "",
                "# === AN7581 FTTR Pass 1 (H3C HM2004-DU variant of openwrt-fttr) ===",
                "CONFIG_PACKAGE_openwrt-fttr=y",
                "CONFIG_FTTR_PLATFORM_H3C_HM2004_DU=y",
                "# CONFIG_FTTR_PLATFORM_FIBERHOME_AN4475_G2 is not set",
                "# CONFIG_FTTR_PLATFORM_TIANYI_TYFZA1 is not set",
            ]
        )

    if boot_pkgs_y:
        out_lines.append("")
        out_lines.append("# === SoC Bootloader Staging Targets ===")
        for pkg in sorted(boot_pkgs_y):
            out_lines.append(f"CONFIG_PACKAGE_{pkg}=y")

    out_lines.append("")
    out_lines.append("# === Superset Extra / Device / Optional Packages (=m) ===")
    for pkg in extra_modules:
        if soc == "an7581" and pkg == "openwrt-fttr":
            continue
        if pkg in boot_pkgs_y:
            continue
        if valid_pkgs and pkg not in valid_pkgs:
            continue
        out_lines.append(f"CONFIG_PACKAGE_{pkg}=m")

    return out_lines


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Generate ImageBuilder superset .config for airoha/an7581 or airoha/an7583"
    )
    parser.add_argument("--soc", required=True, choices=["an7581", "an7583"])
    parser.add_argument("--configs-dir", required=True)
    parser.add_argument("--openwrt-dir", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    lines = build_superset(args.soc, args.configs_dir, args.openwrt_dir)
    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    with open(args.output, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")

    print(
        f"[gen_ib_superset_config] Generated {args.output} for airoha/{args.soc} ({len(lines)} lines)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
