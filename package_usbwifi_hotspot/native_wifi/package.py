"""Build the native USB Wi-Fi NEMESIS installer for Gen5W."""
from __future__ import annotations

import re
import struct
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
OUT = ROOT / "build-native" / "out"
VERMAGIC = "3.18.24-tcc SMP preempt mod_unload ARMv7 p2v8 "


def parse_elf32_ko(ko_path: Path) -> tuple[set[str], dict[str, list[str]], int]:
    data = ko_path.read_bytes()
    if data[:4] != b"\x7fELF" or data[4] != 1:
        raise RuntimeError(f"{ko_path.name} is not a 32-bit ELF binary")
    e_shoff, _, _, _, e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<IIIHHHH", data, 32)
    sections = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        sections.append(struct.unpack_from("<IIIIIIIIII", data, off))
    shstr_off, shstr_size = sections[e_shstrndx][4], sections[e_shstrndx][5]
    shstr = data[shstr_off : shstr_off + shstr_size]

    sec_by_name = {}
    for sh in sections:
        name_end = shstr.find(b"\x00", sh[0])
        name = shstr[sh[0] : name_end].decode("ascii", errors="ignore")
        sec_by_name[name] = sh

    undef_syms: set[str] = set()
    if ".symtab" in sec_by_name and ".strtab" in sec_by_name:
        sym_sh = sec_by_name[".symtab"]
        str_sh = sec_by_name[".strtab"]
        strtab = data[str_sh[4] : str_sh[4] + str_sh[5]]
        sym_off, sym_size, sym_entsize = sym_sh[4], sym_sh[5], sym_sh[9] or 16
        for pos in range(sym_off, sym_off + sym_size, sym_entsize):
            st_name, _, _, st_info, _, st_shndx = struct.unpack_from("<IIIBBH", data, pos)
            if st_shndx == 0 and st_name != 0:
                end = strtab.find(b"\x00", st_name)
                sname = strtab[st_name:end].decode("ascii", errors="ignore")
                if sname:
                    undef_syms.add(sname)

    modinfo: dict[str, list[str]] = {}
    if ".modinfo" in sec_by_name:
        mi_sh = sec_by_name[".modinfo"]
        raw_mi = data[mi_sh[4] : mi_sh[4] + mi_sh[5]]
        for item in raw_mi.split(b"\x00"):
            if b"=" in item:
                k, v = item.decode("ascii", errors="ignore").split("=", 1)
                modinfo.setdefault(k, []).append(v)

    this_mod_size = sec_by_name[".gnu.linkonce.this_module"][5] if ".gnu.linkonce.this_module" in sec_by_name else 0
    return undef_syms, modinfo, this_mod_size


def verify_shell_compat(scripts: dict[str, str]) -> None:
    """Ensure generated shell scripts do not call commands missing on stock Android 4.4.2 mksh."""
    banned = re.compile(
        r"(?:^|[|;&`(\s])(printf|usleep|head|tail|awk|sed|tr|cut|pgrep|pkill|pidof|seq)(?:\s|$|[;|&)`])"
    )
    errors: list[str] = []
    for name, content in scripts.items():
        in_ksh_guard = False
        in_ksh_else = False
        heredoc_end: str | None = None
        for lineno, line in enumerate(content.splitlines(), 1):
            stripped = line.strip()
            if heredoc_end is not None:
                if stripped == heredoc_end:
                    heredoc_end = None
                continue
            if "<<" in line and not stripped.startswith("#"):
                m_hd = re.search(r"<<-?\s*['\"]?([A-Za-z0-9_]+)['\"]?", line)
                if m_hd:
                    heredoc_end = m_hd.group(1)
            if not stripped or stripped.startswith("#"):
                continue
            if "KSH_VERSION" in line and stripped.startswith("if "):
                in_ksh_guard = True
                in_ksh_else = False
                continue
            if in_ksh_guard and stripped == "else":
                in_ksh_else = True
                continue
            if in_ksh_guard and stripped == "fi":
                in_ksh_guard = False
                in_ksh_else = False
                continue
            if in_ksh_else:
                continue
            code_part = re.sub(r"\s+#.*$", "", line)
            m = banned.search(code_part)
            if m:
                errors.append(f"{name}:{lineno}: unguarded '{m.group(1)}' not in stock Android 4.4: {stripped}")
    if errors:
        raise RuntimeError("Shell compatibility check failed:\n" + "\n".join(errors))
    print(f"Verified Android 4.4 mksh shell compatibility across {len(scripts)} script(s)")


def verify_module(path):
    symbols, metadata, size = parse_elf32_ko(path)
    if size != 0x154 or metadata.get("vermagic") != [VERMAGIC]:
        raise ValueError(f"Wrong kernel ABI for {path}")
    if not any(a.startswith("usb:v2357p012D") for a in metadata["alias"]):
        raise ValueError("Missing Archer T3U USB ID")
    if b"rtwlan%d" in path.read_bytes():
        raise ValueError("Expected this package's Realtek module")
    params = {entry.split(":")[0] for entry in metadata["parmtype"]}
    required = {"ifname", "if2name", "rtw_country_code", "rtw_power_mgnt",
                "rtw_ips_mode", "rtw_enusbss", "rtw_en_napi", "rtw_en_gro"}
    if required - params:
        raise ValueError(f"Missing insmod parameters {required - params}")
    print(f"Verified {path.parent.name}/{path.name} ({len(symbols)} undefined symbols)")


def read_helper(name):
    path = OUT / name
    if not path.is_file() or path.stat().st_mtime_ns < (HERE / f"{name}.c").stat().st_mtime_ns:
        raise ValueError(f"Missing or outdated {name}. Run sh native_wifi/build-watch.sh")
    binary = path.read_bytes()
    if binary[:6] != b"\x7fELF\x01\x01" or struct.unpack_from("<HH", binary, 16) != (2, 40):
        raise ValueError(f"Expected {name} to be an ELF32 ARM executable")
    offset = struct.unpack_from("<I", binary, 28)[0]
    size, count = struct.unpack_from("<HH", binary, 42)
    if any(struct.unpack_from("<I", binary, offset + i * size)[0] in (2, 3) for i in range(count)):
        raise ValueError(f"{name} must be statically linked")
    return binary


def build():
    scripts = {name: (HERE / name).read_text() for name in
               ("wifi.sh", "service.sh", "remove.sh", "status.sh")}
    verify_shell_compat(scripts)
    modules = [OUT / soc / "88x2bu.ko" for soc in ("tcc897x", "tcc803x")]
    for path in modules:
        verify_module(path)
    helpers = {f"bin/{name}": read_helper(name) for name in ("wlan-watch", "tether-ap")}
    package = OUT / "usbwifi.native.zip"
    with zipfile.ZipFile(package, "w", zipfile.ZIP_DEFLATED) as z:
        z.write(HERE / "NEMESIS.data", "NEMESIS.data")
        for name, code in {**scripts, **helpers}.items():
            info = zipfile.ZipInfo(name)
            info.external_attr = 0o100755 << 16
            z.writestr(info, code, compress_type=zipfile.ZIP_DEFLATED)
        for path in modules:
            z.write(path, "modules/" + path.relative_to(OUT).as_posix())
    bundle = ROOT.parent / "HKG_T3U_Tether.zip"
    with zipfile.ZipFile(bundle, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("NEMESIS.data", "[nemesis]\nversion=1.0\ntype=install\npath=packages/usbwifi.native.zip\n")
        z.write(package, "packages/usbwifi.native.zip")
    print(bundle)


if __name__ == "__main__":
    build()
