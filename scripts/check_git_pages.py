"""Regenerate the stateless character maps used by Git checkout from local iconv.

The executable under test uses only Lean operations on the checked-in data.
The generator never reads project files, Git objects or npm output.
"""

import base64
from pathlib import Path
import subprocess
import sys
import tempfile

from reference import BIN, ROOT, isolated_env
from test_ports import guard


TABLE = ROOT / "Vnpm/Archive/GitPageData.lean"
PAGES = {
    "gb2312": "GB2312 CN-GB EUC-CN EUCCN CSGB2312",
    "gbk": "GBK GB13000 CP936 MS936 WINDOWS-936",
    "gb18030": "GB18030",
    "big5": "BIG5 BIG-5 BIG-FIVE BIGFIVE CN-BIG5 CP950",
    "sjis": "SJIS SHIFT-JIS SHIFT_JIS CSSHIFTJIS MS_KANJI",
    "cp932": "CP932 MS932 SJIS-OPEN SJIS-WIN WINDOWS-31J",
    "eucjp": "EUC-JP EUCJP CSEUCPKDFMTJAPANESE UJIS",
    "eucjpms": "EUC-JP-MS EUCJP-MS EUCJP-OPEN EUCJP-WIN",
    "euckr": "EUC-KR EUCKR CSEUCKR",
    "cp949": "CP949 MSCP949 UHC",
    "johab": "JOHAB MSCP1361 CP1361",
    "ibm932": "IBM932 IBM-932 CSIBM932",
    "ibm943": "IBM943 IBM-943 CSIBM943",
    "cp1250": "CP1250 WINDOWS-1250 MS-EE",
    "cp1251": "CP1251 WINDOWS-1251 MS-CYRL",
    "cp1253": "CP1253 WINDOWS-1253 MS-GREEK",
    "cp1254": "CP1254 WINDOWS-1254 MS-TURK",
    "cp1255": "CP1255 WINDOWS-1255 MS-HEBR",
    "cp1256": "CP1256 WINDOWS-1256 MS-ARAB",
    "cp1257": "CP1257 WINDOWS-1257",
    "cp1258": "CP1258 WINDOWS-1258",
    "cp874": "CP874 WINDOWS-874",
    "tis620": "TIS620 TIS-620 TIS620-0 TIS620.2529-1 TIS620.2533-0",
    "koi8r": "KOI8-R KOI8R CSKOI8R",
    "koi8u": "KOI8-U KOI8U",
    "koi8ru": "KOI8-RU",
    "koi8t": "KOI8-T",
    "koi8": "KOI8 KOI-8",
    "mac": "MACINTOSH MAC CSMACINTOSH",
    "maccyr": "MAC-CYRILLIC MACCYRILLIC MACUK MACUKRAINIAN MAC-UK",
    "msmaccyr": "MS-MAC-CYRILLIC MSMACCYRILLIC",
    "macis": "MAC-IS MACIS",
    "macce": "MAC-CENTRALEUROPE",
    "macsami": "MAC-SAMI",
    "cp437": "CP437 IBM437 437 CSPC8CODEPAGE437",
    "cp850": "CP850 IBM850 CSPC850MULTILINGUAL 850",
    "cp866": "CP866 IBM866 866 CSIBM866",
    "us": "ASCII US-ASCII ANSI_X3.4-1968 ANSI_X3.4-1986 ANSI_X3.4 CP367 CSASCII IBM367 ISO-IR-6 ISO646-US US",
    "iso2": "ISO-8859-2 ISO8859-2 ISO88592 ISO_8859-2 ISO_8859-2:1987 ISO-IR-101 LATIN2 L2 CSISOLATIN2",
    "iso3": "ISO-8859-3 ISO8859-3 ISO88593 ISO_8859-3 ISO_8859-3:1988 ISO-IR-109 LATIN3 L3 CSISOLATIN3",
    "iso4": "ISO-8859-4 ISO8859-4 ISO88594 ISO_8859-4 ISO_8859-4:1988 ISO-IR-110 LATIN4 L4 CSISOLATIN4",
    "iso5": "ISO-8859-5 ISO8859-5 ISO88595 ISO_8859-5 ISO_8859-5:1988 ISO-IR-144 CYRILLIC CSISOLATINCYRILLIC",
    "iso6": "ISO-8859-6 ISO8859-6 ISO88596 ISO_8859-6 ISO_8859-6:1987 ISO-IR-127 ECMA-114 ASMO-708 ARABIC CSISOLATINARABIC",
    "iso7": "ISO-8859-7 ISO8859-7 ISO88597 ISO_8859-7 ISO_8859-7:1987 ISO_8859-7:2003 ISO-IR-126 ECMA-118 ELOT_928 GREEK GREEK8 CSISOLATINGREEK",
    "iso8": "ISO-8859-8 ISO8859-8 ISO88598 ISO_8859-8 ISO_8859-8:1988 ISO-IR-138 HEBREW CSISOLATINHEBREW",
    "iso9": "ISO-8859-9 ISO8859-9 ISO88599 ISO_8859-9 ISO_8859-9:1989 ISO-IR-148 LATIN5 L5 CSISOLATIN5",
    "iso10": "ISO-8859-10 ISO8859-10 ISO885910 ISO_8859-10 ISO_8859-10:1992 ISO-IR-157 LATIN6 L6 CSISOLATIN6",
    "iso11": "ISO-8859-11 ISO8859-11 ISO885911",
    "iso13": "ISO-8859-13 ISO8859-13 ISO885913 LATIN7 L7 ISO-IR-179",
    "iso14": "ISO-8859-14 ISO8859-14 ISO885914 ISO_8859-14 ISO_8859-14:1998 ISO-IR-199 LATIN8 L8 ISO-CELTIC",
    "iso16": "ISO-8859-16 ISO8859-16 ISO885916 ISO_8859-16 ISO_8859-16:2001 ISO-IR-226 LATIN10 L10",
    "iso9e": "ISO-8859-9E ISO8859-9E ISO88599E ISO_8859-9E",
}
BLOCK = 64
MISSING = 0xffffff
EMPTY = 0xfffffe
QUAD = 0x10000


def encoded(data):
    """Pack one/two/three-byte forms directly, and GB four-byte forms by index."""
    if not data:
        return EMPTY
    if len(data) == 4:
        a, b, c, d = data
        if not (0x81 <= a <= 0xfe and 0x30 <= b <= 0x39 and 0x81 <= c <= 0xfe and 0x30 <= d <= 0x39):
            raise AssertionError(("four-byte form", data))
        return QUAD + (((a - 129) * 10 + b - 48) * 126 + c - 129) * 10 + d - 48
    word = int.from_bytes(data, "big")
    if len(data) > 3 or len(data) == 3 and not (0x800000 <= word < EMPTY) or len(data) == 2 and word < 256:
        raise AssertionError(("ambiguous encoding", data))
    return word


def mapping(helper, names, env, verify):
    name, *aliases = names.split()
    records = subprocess.check_output([helper, name], cwd=helper.parent, env=env, timeout=30)
    for alias in aliases:
        if subprocess.check_output([helper, alias], cwd=helper.parent, env=env, timeout=30) != records:
            raise AssertionError((name, "alias differs", alias))
    if verify:
        actual = subprocess.check_output(guard([], [BIN / "dataProbe", "gitEncodingRows", name]),
                                         cwd=helper.parent, env=env, timeout=45)
        if actual != records:
            offset = next((i for i, (a, b) in enumerate(zip(actual, records)) if a != b),
                          min(len(actual), len(records)))
            raise AssertionError((name, "scalar mapping at byte", offset, len(actual), len(records),
                                  actual[offset:offset + 16], records[offset:offset + 16]))
    table = [MISSING] * 0x110000
    offset, previous = 0, -1
    while offset < len(records):
        code = int.from_bytes(records[offset:offset + 3], "little")
        count = records[offset + 3]
        value = encoded(records[offset + 4:offset + count + 4])
        offset += 4 + count
        if code <= previous or code > 0x10ffff or 0xd800 <= code <= 0xdfff:
            raise AssertionError((name, previous, code))
        previous = code
        table[code] = value
    ascii_map = list(range(128))
    if name == "JOHAB":
        ascii_map[92] = MISSING
    if name in ("IBM932", "IBM943"):
        ascii_map[26], ascii_map[28], ascii_map[127] = 127, 26, 28
    if offset != len(records) or table[:128] != ascii_map:
        raise AssertionError((name, "incomplete or incompatible mapping", offset, len(records)))
    return table


def uniform(row):
    if row[0] == MISSING and all(v == MISSING for v in row):
        return 0
    if QUAD <= row[0] < 0x800000 and all(v == row[0] + i for i, v in enumerate(row)):
        return row[0]
    return None


def indexes(table, planes, blocks):
    """Each plane and block is empty, linear or an index into the next level."""
    for start in range(0, len(table), 65536):
        section = table[start:start + 65536]
        value = uniform(section)
        if value is not None:
            yield value
            continue
        cells_in_plane = []
        for j in range(0, 65536, BLOCK):
            row = tuple(section[j:j + BLOCK])
            cell = uniform(row)
            if cell is None:
                cell = blocks.setdefault(row, len(blocks) + 1)
            cells_in_plane.append(cell)
        yield planes.setdefault(tuple(cells_in_plane), len(planes) + 1)


def cells(words):
    return base64.b64encode(b"".join(v.to_bytes(3, "big") for v in words)).decode("ascii")


def generate(env, verify):
    planes, blocks = {}, {}
    lines = [
        "-- Generated by scripts/check_git_pages.py using the local stateless encoding maps.",
        "-- One 24-bit cell per four Base64 characters. See GitCodePage.lean.",
        "namespace Vnpm.Archive.GitCodePage.Data",
        "",
    ]
    with tempfile.TemporaryDirectory(prefix="git-encodings-", dir=env["TMPDIR"]) as td:
        helper = Path(td) / "codepoints"
        subprocess.run(["/usr/bin/cc", "-std=c17", "-O2", "-Wall", "-Wextra", "-Werror",
                        ROOT / "scripts/git_codepoints.c", "-o", helper], cwd=td, env=env, check=True, timeout=30)
        for field, names in PAGES.items():
            index = cells(indexes(mapping(helper, names, env, verify), planes, blocks))
            lines.extend([f'def {field} := "{index}".toUTF8', ""])
    if not 0 < len(planes) < QUAD or not 0 < len(blocks) < QUAD:
        raise AssertionError(("block count", len(blocks)))
    plane_data = cells(v for plane in planes for v in plane)
    lines.extend([f'def planes := "{plane_data}".toUTF8', ""])
    body = cells(v for row in blocks for v in row)
    lines.extend([f'def blocks := "{body}".toUTF8', "", "end Vnpm.Archive.GitCodePage.Data", ""])
    return "\n".join(lines).encode("ascii"), len(blocks)


def check_git_pages(env, write=False):
    data, count = generate(env, not write)
    if write:
        TABLE.write_bytes(data)
    if TABLE.read_bytes() != data:
        raise AssertionError("The host iconv tables differ from the checked-in Git character data")
    action = "generated" if write else "verified"
    total = sum(len(names.split()) for names in PAGES.values())
    print(f"Git character maps: {len(PAGES)} pages ({total} names) {action} across 1,112,064 scalars, "
          f"{count} shared blocks.")


if __name__ == "__main__":
    if sys.argv[1:] not in ([], ["--write"]):
        raise SystemExit("usage: check_git_pages.py [--write]")
    with tempfile.TemporaryDirectory(prefix="vnpm-pages-") as tmp:
        check_git_pages(isolated_env(Path(tmp)), sys.argv[1:] == ["--write"])
