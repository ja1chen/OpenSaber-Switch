#!/usr/bin/env python3
"""Read-only, standard-library NPDM audit for the Open Saber native profile.

Models the KAC types actually used by this profile against public Atmosphere
loader/kernel rules. Unsupported KAC types fail closed, not silently PASS.
This is NOT Nintendo signature verification, hardware execution, or proof that
every firmware/device/service will accept or successfully run the program.
Candidates change both handle words IN MEMORY ONLY; input files are never edited.
"""
import argparse
import hashlib
import json
import struct
from pathlib import Path

SOURCES = {
    "kernel_fields": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/libraries/libmesosphere/include/mesosphere/kern_k_capabilities.hpp",
    "kernel_validation": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/libraries/libmesosphere/source/kern_k_capabilities.cpp",
    "kernel_process_validation": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/libraries/libmesosphere/source/kern_k_process.cpp",
    "loader_restrictions": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/stratosphere/loader/source/ldr_capabilities.cpp",
    "metadata_layout": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/libraries/libstratosphere/include/stratosphere/ldr/ldr_types.hpp",
    "metadata_validation": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/stratosphere/loader/source/ldr_meta.cpp",
    "filesystem_validation": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/libraries/libstratosphere/source/fssrv/fssrv_access_control.cpp",
    "handle_table_defaults": "https://github.com/Atmosphere-NX/Atmosphere/blob/master/libraries/libmesosphere/include/mesosphere/kern_k_handle_table.hpp",
}


def unpack(data, fmt, offset):
    return struct.unpack_from("<" + fmt, data, offset)


def cap_type(word):
    return ((~word & 0xffffffff) & ((word + 1) & 0xffffffff)).bit_length() - 1 if word != 0xffffffff else 32


def validate_npdm(data, expected_program_id=None):
    errors = []
    report = {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data), "errors": errors}

    def check(condition, message):
        if not condition:
            errors.append(message)
        return condition

    def extent(label, start, size, minimum, total):
        return check(start >= minimum and size >= 0 and start <= total and size <= total - start, label + ": invalid extent")

    if not check(0x80 <= len(data) <= 0x8000, "META: invalid file size"):
        report["pass"] = False
        return report
    check(data[:4] == b"META", "META: invalid magic")
    aci, acis, acid, acids = unpack(data, "4I", 0x70)
    if not all([extent("ACI0", aci, acis, 0x80, len(data)), extent("ACID", acid, acids, 0x80, len(data)),
                check(acis >= 0x40, "ACI0: header truncated"), check(acids >= 0x240, "ACID: header truncated")]):
        report["pass"] = False
        return report
    check(aci + acis <= acid or acid + acids <= aci, "META: overlapping ACID/ACI0 (project profile)")
    check(data[aci:aci+4] == b"ACI0", "ACI0: invalid magic")
    check(data[acid+0x200:acid+0x204] == b"ACID", "ACID: invalid magic")
    flags, flags1, priority, core = unpack(data, "4B", 0xc)
    address_space = (flags >> 1) & 7
    report["META"] = {"flags0": flags, "flags1": flags1, "64_bit": bool(flags & 1), "address_space": address_space,
                      "main_priority": priority, "default_core": core, "system_resource_size": unpack(data, "I", 0x14)[0],
                      "version": unpack(data, "I", 0x18)[0], "stack_bytes": unpack(data, "I", 0x1c)[0],
                      "signature_key_generation": unpack(data, "I", 4)[0]}
    check(address_space <= 4, "META: unknown address space")
    check(bool(flags & 1) and address_space == 3, "META: expected AArch64/39-bit profile")
    check(flags == 7, "META: flags0 outside fixed 0x07 project profile")
    check(flags1 == 0, "META: unsupported nonzero flags1 in this legacy profile")
    resources = report["META"]["system_resource_size"]
    check(resources <= 0x1fe00000 and resources % 0x200000 == 0, "META: invalid system resource size")
    check(report["META"]["stack_bytes"] > 0 and report["META"]["stack_bytes"] % 0x1000 == 0, "META: invalid main stack (project profile)")
    program_id = unpack(data, "Q", aci+0x10)[0]
    low, high = unpack(data, "QQ", acid+0x210)
    acid_flags = unpack(data, "I", acid+0x20c)[0]
    report["program_id"] = f"{program_id:016x}"
    report["ACID_header"] = {"program_id_min": f"{low:016x}", "program_id_max": f"{high:016x}", "flags": acid_flags,
                             "pool_partition": (acid_flags >> 2) & 15, "production": bool(acid_flags & 1),
                             "signed_message_size": unpack(data, "I", acid+0x204)[0], "signature_all_zero": not any(data[acid:acid+0x100])}
    check(low <= program_id <= high, "ACI0: program ID not in ACID range")
    if expected_program_id is not None:
        check(program_id == expected_program_id, "ACI0: unexpected program ID")
    check(bool(acid_flags & 1), "ACID: production bit missing")
    check(((acid_flags >> 2) & 15) == 0, "ACID: expected application pool")
    check(data[acid+0x208:acid+0x20c] == bytes(4), "ACID: nonzero version/reserved fields outside audited legacy profile")
    check(unpack(data, "I", acid+0x204)[0] == acids - 0x100, "ACID: signed-message extent mismatch")

    sections = {}
    for label, base, size, sub, minimum in [("ACI0", aci, acis, 0x20, 0x40), ("ACID", acid, acids, 0x220, 0x240)]:
        fo, fs, so, ss, ko, ks = unpack(data, "6I", base+sub)
        if not all(extent(label+":"+n, o, z, minimum, size) for n,o,z in [("FS",fo,fs),("SAC",so,ss),("KAC",ko,ks)]):
            continue
        subregions = [("FS",fo,fs),("SAC",so,ss),("KAC",ko,ks)]
        for idx, (name_a, off_a, len_a) in enumerate(subregions):
            for name_b, off_b, len_b in subregions[idx+1:]:
                check(len_a == 0 or len_b == 0 or off_a+len_a <= off_b or off_b+len_b <= off_a,
                      f"{label}: overlapping {name_a}/{name_b} (project profile)")
        if not check(ks % 4 == 0, label+": KAC not word aligned"):
            continue
        services, cursor = [], 0
        sac = data[base+so:base+so+ss]
        while cursor < len(sac):
            control = sac[cursor]
            length = (control & 7) + 1
            if not check(cursor+1+length <= len(sac), label+": SAC truncated"):
                break
            name = sac[cursor+1:cursor+1+length]
            check(control & 0x78 == 0, label+": SAC reserved bits used")
            check(all(0x21 <= c <= 0x7e for c in name), label+": invalid SAC name in project profile")
            check(b"*" not in name, label+": wildcard SAC not supported by this validator")
            services.append((bool(control & 0x80), name.decode("ascii", errors="replace")))
            cursor += 1+length
        check(len(set(services)) == len(services), label+": duplicate SAC entry")

        fsdata = data[base+fo:base+fo+fs]
        min_fs_size = 0x1c if label == "ACI0" else 0x2c
        fsinfo = {}
        if check(len(fsdata) >= min_fs_size, label+": FS header too small"):
            version = fsdata[0]
            mask = unpack(fsdata, "Q", 4)[0]
            fsinfo = {"version": version, "mask": mask}
            check(version == 1, label+": only FS version1 audited")
            if label == "ACI0":
                co, cs, so2, ss2 = unpack(fsdata, "4I", 0xc)
                extent(label+": content-owner data", co, cs, 0x1c, len(fsdata))
                extent(label+": save-owner data", so2, ss2, 0x1c, len(fsdata))
                check(cs == 0 and ss2 == 0, label+": nonempty owner lists not supported by this validator")
            else:
                check(fsdata[1] == 0 and fsdata[2] == 0, label+": nonempty owner lists not supported by this validator")

        caps, unique, svc_indices = [], set(), set()
        for j, (word,) in enumerate(struct.iter_unpack("<I", data[base+ko:base+ko+ks])):
            typ = cap_type(word)
            offset = base+ko+j*4
            prefix = f"{label}: KAC[{j}]@0x{offset:x}"
            cap = {"type": typ, "word": word, "offset": offset}
            if typ in (3,13,14,15,16):
                check(typ not in unique, prefix+": duplicate single-use type")
                unique.add(typ)
            if typ == 3:
                cap.update(lowest_priority=(word>>4)&63, highest_priority=(word>>10)&63,
                           min_core=(word>>16)&255, max_core=(word>>24)&255)
                check(4 <= cap["highest_priority"] <= cap["lowest_priority"] <= 63, prefix+": invalid priority range")
                check(0 <= cap["min_core"] <= cap["max_core"] < 4, prefix+": invalid Switch1 core range")
            elif typ == 4:
                index, mask = word>>29, (word>>5)&0xffffff
                cap.update(index=index, mask=mask, svcs=[index*24+k for k in range(24) if mask&(1<<k)])
                check(index not in svc_indices, prefix+": duplicate syscall block")
                svc_indices.add(index)
                check(all(svc < 0xc0 for svc in cap["svcs"]), prefix+": syscall out of range")
            elif typ == 13:
                cap.update(application_type=(word>>14)&7, reserved=word>>17)
                check(cap["reserved"] == 0, prefix+": ProgramType reserved bits used")
                check(cap["application_type"] == 1, prefix+": expected Application type")
            elif typ == 14:
                cap.update(kernel_minor=(word>>15)&15, kernel_major=word>>19)
                check(cap["kernel_major"] >= 3, prefix+": kernel major below supported minimum 3")
            elif typ == 15:
                cap.update(handle_table_size=(word>>16)&0x3ff, reserved=word>>26)
                check(cap["reserved"] == 0, prefix+f": HandleTable reserved bits used ({cap['reserved']}); kernel ResultReservedUsed")
            elif typ == 16:
                cap.update(allow_debug=bool(word&(1<<17)), force_debug_prod=bool(word&(1<<18)),
                           force_debug=bool(word&(1<<19)), reserved=word>>20)
                check(cap["reserved"] == 0, prefix+": DebugFlags reserved bits used")
                check(sum(cap[k] for k in ("allow_debug","force_debug_prod","force_debug")) <= 1, prefix+": incompatible debug flags")
            elif typ != 32:
                check(False, prefix+f": unsupported KAC type {typ}; fail closed")
            caps.append(cap)
        check(3 in unique, label+": missing core/priority capability")
        check({13,14,15,16} <= unique, label+": incomplete audited application KAC profile")
        sections[label] = {"filesystem": fsinfo, "services": services, "caps": caps}
        report[label] = sections[label]

    if "ACI0" in sections and "ACID" in sections:
        req, permit = sections["ACI0"], sections["ACID"]
        check(set(req["services"]) <= set(permit["services"]), "ACI0: SAC exceeds ACID")
        if req["filesystem"] and permit["filesystem"]:
            check(req["filesystem"]["mask"] & ~permit["filesystem"]["mask"] == 0, "ACI0: FS permissions exceed ACID")
            check(req["filesystem"]["version"] == permit["filesystem"]["version"], "ACI0: FS version differs from ACID")
        for c in req["caps"]:
            t = c["type"]
            limits = [a for a in permit["caps"] if a["type"] == t]
            valid = t == 32
            for a in limits:
                if t == 3:
                    valid |= (a["highest_priority"] <= c["highest_priority"] <= c["lowest_priority"] <= a["lowest_priority"] and
                              a["min_core"] <= c["min_core"] <= c["max_core"] <= a["max_core"])
                    check(c["highest_priority"] <= priority <= c["lowest_priority"], "META: main priority outside ACI0")
                    check(c["min_core"] <= core <= c["max_core"], "META: default core outside ACI0")
                elif t in (4,13,14):
                    # Atmosphere loader currently requires an exact syscall-block match,
                    # not just subset; application type and kernel version also exact.
                    valid |= c["word"] == a["word"]
                elif t == 15:
                    valid |= c["handle_table_size"] <= a["handle_table_size"]
                elif t == 16:
                    valid |= c["word"] & a["word"] == c["word"]
            check(valid, f"ACI0: KAC type {t} exceeds/mismatches ACID loader restriction")
    report["pass"] = not errors
    report["scope"] = "Selected legacy Switch1 application NPDM structural and modeled current public loader/kernel permission rules; not signatures, all firmware/device compatibility, services at runtime, or hardware launch."
    report["not_verified"] = ["Nintendo signatures/trust chain", "actual installed NSP", "actual firmware/kernel compatibility", "runtime service availability and permissions", "device execution"]
    return report


def candidate_handles(data, size):
    if not 1 <= size <= 1023:
        raise ValueError("Explicit candidate handle size must fit 10 bits: 1..1023")
    out = bytearray(data)
    aci, _, acid, _ = unpack(data, "4I", 0x70)
    for base, sub in ((aci,0x30),(acid,0x230)):
        offset, size_bytes = unpack(data, "II", base+sub)
        matches = 0
        for pos in range(base+offset, base+offset+size_bytes, 4):
            if cap_type(unpack(data,"I",pos)[0]) == 15:
                struct.pack_into("<I",out,pos,(size<<16)|0x7fff)
                matches += 1
        if matches != 1:
            raise ValueError("Expected exactly one HandleTable in each KAC")
    return bytes(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("npdm", type=Path)
    parser.add_argument("--program-id", type=lambda x:int(x,16), default=0x0100d07a5abe0000)
    parser.add_argument("--candidate-handles", type=int)
    args = parser.parse_args()
    original = args.npdm.read_bytes()
    data = candidate_handles(original,args.candidate_handles) if args.candidate_handles is not None else original
    report = validate_npdm(data,args.program_id)
    report["input"] = str(args.npdm)
    report["candidate_in_memory_only"] = args.candidate_handles
    report["changed_offsets"] = [hex(i) for i,(a,b) in enumerate(zip(original,data)) if a!=b]
    report["sources_checked_utc"] = "2026-10-24"
    report["sources"] = SOURCES
    print(json.dumps(report,indent=2))
    raise SystemExit(0 if report["pass"] else 1)


if __name__ == "__main__":
    main()
