#!/usr/bin/env python3
"""Independent, standard-library-only fixed HBP layout/padding verifier.

No decryption, key access, file discovery, or residual-byte rendering.
verify_nca takes a caller-supplied decoded PUBLIC header or reference layout.
This complements, rather than replaces, payload identity/signature checks.
"""
from __future__ import annotations
import hashlib
import struct


class LayoutError(ValueError):
    pass


def require(ok, label):
    if not ok:
        raise LayoutError(label)


def take(data, start, size):
    require(0 <= start <= len(data) and 0 <= size <= len(data)-start,
            "Structure range outside enclosing extent")
    return data[start:start+size]


def unpack(fmt, data, start=0):
    return struct.unpack('<'+fmt, take(data, start, struct.calcsize('<'+fmt)))


def digest(data):
    return hashlib.sha256(data).digest()


def align(n, unit):
    return (n + unit - 1) // unit * unit


def romfs_hash(parent, name):
    value = parent ^ 123456789
    for char in name:
        value = ((value >> 5) | (value << 27)) & 0xFFFFFFFF
        value ^= char
    return value


class Audit:
    def __init__(self):
        self.regions = []
        self.hash_checks = 0

    def zero(self, data, start, end, category, context):
        part = take(data, start, end-start)
        self.regions.append(dict(category=category, context=context,
                                 start=start, end=end, bytes=end-start,
                                 nonzero_bytes=sum(x != 0 for x in part)))

    def hashed(self, data, expected, label):
        require(digest(data) == expected, label)
        self.hash_checks += 1

    def report(self):
        summary = {}
        for item in self.regions:
            row = summary.setdefault(item['category'], dict(regions=0, bytes=0, nonzero_bytes=0))
            for k in ('bytes', 'nonzero_bytes'):
                row[k] += item[k]
            row['regions'] += 1
        return dict(padding_all_zero=all(not x['nonzero_bytes'] for x in self.regions),
                    padding_bytes_checked=sum(x['bytes'] for x in self.regions),
                    nonzero_padding_bytes=sum(x['nonzero_bytes'] for x in self.regions),
                    hash_checks=self.hash_checks, categories=summary, regions=self.regions)


def parse_pfs(data, audit=None, context='PFS'):
    audit = audit or Audit()
    magic, count, string_size, reserved = unpack('4sIII', data)
    require(magic == b'PFS0' and 0 < count <= 32, 'PFS magic/count')
    require(string_size <= 4096, 'PFS string-table bound')
    audit.zero(data, 12, 16, 'pfs_reserved', context)
    string_start = 16 + 24*count
    names = take(data, string_start, string_size)
    payload_base = string_start + string_size
    files = {}
    cursor = name_cursor = 0
    for i in range(count):
        off, size, name_offset, _ = unpack('QQII', data, 16+24*i)
        require(off == cursor and size > 0, 'PFS payloads must be contiguous and nonempty')
        require(name_offset == name_cursor and name_offset < len(names), 'PFS names must be contiguous')
        end = names.find(b'\0', name_offset)
        require(end > name_offset, 'PFS terminated nonempty name')
        name_bytes = names[name_offset:end]
        require(all(32 <= x < 127 for x in name_bytes) and b'/' not in name_bytes, 'PFS simple name')
        name = name_bytes.decode('ascii')
        require(name not in files, 'PFS duplicate name')
        files[name] = take(data, payload_base+off, size)
        audit.zero(data, 16+24*i+20, 16+24*i+24, 'pfs_reserved', context)
        cursor = off+size
        name_cursor = end+1
    audit.zero(names, name_cursor, len(names), 'pfs_unused_names', context)
    require(payload_base+cursor == len(data), 'PFS has unexplained trailing extent')
    return files


def check_cnmt(data, audit, context):
    require(len(data) >= 48+32, 'CNMT too short')
    extension, count, meta_count = unpack('HHH', data, 0xE)
    require(extension == 16 and count == 2 and meta_count == 0, 'Fixed CNMT layout')
    require(len(data) == 48+56*count+32, 'CNMT extent')
    audit.zero(data, 0xD, 0xE, 'cnmt_reserved', context)
    audit.zero(data, 0x14, 0x20, 'cnmt_reserved', context)
    audit.zero(data, 0x2C, 0x30, 'cnmt_reserved', context)
    for i in range(count):
        audit.zero(data, 48+56*i+55, 48+56*i+56, 'cnmt_id_offset', context)
    audit.hashed(data[:-32], data[-32:], 'CNMT digest')


def check_romfs(data, audit, context):
    hd, dh, dhs, dt, dts, fh, fhs, ft, fts, payload = unpack('10Q', data)
    require(hd == 80 and payload == 512, 'Fixed RomFS header/data layout')
    require(dhs >= 12 and dhs % 4 == 0 and fhs >= 12 and fhs % 4 == 0,
            'RomFS hash table sizes')
    require(dt == dh+dhs and fh == dt+dts and ft == fh+fhs and ft+fts == len(data),
            'RomFS metadata must be contiguous through raw EOF')
    for start, size in ((dh,dhs),(dt,dts),(fh,fhs),(ft,fts)):
        take(data, start, size)
    audit.zero(data, hd, payload, 'romfs_header_gap', context)
    # These generated images have only a root directory; do not infer arbitrary layouts.
    require(dts == 24, 'Expected frozen flat RomFS root directory')
    parent, sibling, child, first_file, hashlink, name_size = unpack('6I', data, dt)
    require(parent == 0 and sibling == 0xFFFFFFFF and child == 0xFFFFFFFF and
            hashlink == 0xFFFFFFFF and name_size == 0,
            'RomFS root fields')
    require(dhs == 12, 'Frozen root directory hash-table size')
    expected_dir = [0xFFFFFFFF]*3
    expected_dir[romfs_hash(0,b'')%3] = 0
    require(list(unpack('3I',data,dh)) == expected_dir, 'RomFS root hash buckets')
    audit.zero(data, dt+24, dt+dts, 'romfs_directory_name_alignment', context)
    off = cursor = count = 0
    file_hashes = [0xFFFFFFFF]*(fhs//4)
    previous_name = None
    while off < fts:
        parent, sibling, start, size, hashlink, name_size = unpack('IIQQII', data, ft+off)
        require(parent == 0 and name_size > 0, 'RomFS flat nonempty file name')
        entry_end = align(off+32+name_size, 4)
        require(entry_end <= fts, 'RomFS file entry extent')
        name = take(data, ft+off+32, name_size)
        require(all(32 <= x < 127 for x in name) and b'/' not in name, 'RomFS simple file name')
        require(previous_name is None or name > previous_name, 'RomFS distinct sorted file names')
        previous_name = name
        bucket = romfs_hash(parent,name)%len(file_hashes)
        require(hashlink == file_hashes[bucket], 'RomFS file hash chain')
        file_hashes[bucket] = off
        require(sibling == (entry_end if entry_end < fts else 0xFFFFFFFF), 'RomFS sibling chain')
        require(start == align(cursor,16), 'RomFS files must follow exact 16-byte alignment')
        audit.zero(data, payload+cursor, payload+start, 'romfs_interfile_gap', context)
        require(payload+start+size <= dh, 'RomFS payload overlaps metadata')
        take(data, payload+start, size)
        audit.zero(data, ft+off+32+name_size, ft+entry_end, 'romfs_file_name_alignment', context)
        cursor = start+size
        off = entry_end
        count += 1
    require(off == fts and dh == align(payload+cursor,4), 'RomFS final metadata alignment')
    require(first_file == (0 if count else 0xFFFFFFFF), 'RomFS root file link')
    expected_buckets = 3 if count < 3 else count|1
    if count >= 19:
        expected_buckets = count
        while any(expected_buckets % prime == 0 for prime in (2,3,5,7,11,13,17)):
            expected_buckets += 1
    require(fhs == 4*expected_buckets and list(unpack(str(fhs//4)+'I',data,fh)) == file_hashes,
            'RomFS file hash buckets')
    audit.zero(data, payload+cursor, dh, 'romfs_metadata_gap', context)


def check_nca_header(head, audit, context):
    typ = head[0x205]
    audit.zero(head, 0, 0x100, 'nca_fixed_signature_unused', context)
    if typ != 0:
        audit.zero(head, 0x100, 0x200, 'nca_signature2_unused', context)
    for start, end in ((0x218,0x21C),(0x221,0x230),(0x340,0x400)):
        audit.zero(head, start, end, 'nca_header_reserved', context)
    audit.zero(head, 0x230, 0x240, 'nca_rights_id', context)
    audit.zero(head, 0x300, 0x340, 'nca_unused_plaintext_key_area', context)


def verify_nca(data, header, *, header_is_actual_public=True, context='NCA', audit=None):
    """header_is_actual_public=False skips ALL assertions about actual encrypted header fields."""
    audit = audit or Audit()
    require(len(header) == 0xC00 and header[0x200:0x204] == b'NCA3', 'Decoded public header required')
    require(unpack('Q', header, 0x208)[0] == len(data), 'NCA size/layout mismatch')
    require(header[0x205] in (0,1,2), 'Fixed Program/Meta/Control content types')
    if header_is_actual_public:
        check_nca_header(header, audit, context)
    cursor = 0xC00
    section_count = 0
    for i in range(4):
        entry = 0x240+i*16
        start, end = unpack('II', header, entry)
        fh = take(header, 0x400+512*i, 512)
        if start == end == 0:
            if header_is_actual_public:
                audit.zero(header, entry, entry+16, 'nca_unused_section_entry', context)
                audit.zero(header, 0x280+i*32, 0x280+(i+1)*32, 'nca_unused_section_hash', context)
                audit.zero(fh, 0, 512, 'nca_unused_fs_header', context)
            continue
        start *= 512
        end *= 512
        require(start == cursor and end > start, 'NCA section extents must be contiguous')
        sec = take(data, start, end-start)
        cursor = end
        section_count += 1
        label = context+'/section'+str(i)
        require(fh[4] == 1, 'Only known plaintext sections supported')
        if header_is_actual_public:
            require(header[entry+8] == 1, 'NCA section flag')
            audit.zero(header, entry+9, entry+16, 'nca_section_entry_reserved', label)
            audit.hashed(fh, take(header, 0x280+i*32,32), 'NCA FS header hash')
            audit.zero(fh,5,8,'nca_fs_reserved',label)
            audit.zero(fh,0x140,0x148,'nca_unused_section_counter',label)
            audit.zero(fh,0x148,512,'nca_fs_reserved',label)
        sb = fh[8:0x140]
        if fh[3] == 2:
            block, always, ho, hs, po, ps = unpack('II4Q', sb, 32)
            require(block > 0 and always == 2 and ho == 0, 'PFS section parameters')
            require(hs == ((ps+block-1)//block)*32, 'PFS exact digest count')
            require(po == hs + (512-hs%512), 'HBP PFS hash-table alignment')
            hashes = take(sec,ho,hs)
            payload_data = take(sec,po,ps)
            require(len(sec) == align(po+ps,512), 'PFS section final extent')
            audit.zero(sec, ho+hs, po, 'pfs_hash_alignment', label)
            audit.zero(sec, po+ps, len(sec), 'pfs_section_tail', label)
            if header_is_actual_public:
                audit.hashed(hashes,sb[:32],'PFS master hash')
                audit.zero(sb,0x48,len(sb),'pfs_superblock_reserved',label)
            for k in range((ps+block-1)//block):
                audit.hashed(payload_data[k*block:(k+1)*block], hashes[k*32:(k+1)*32], 'PFS block digest')
            files = parse_pfs(payload_data,audit,label)
            for name, payload_data in files.items():
                if name.endswith('.cnmt'):
                    check_cnmt(payload_data,audit,label)
        elif fh[3] == 3:
            magic, ident, master, count = unpack('4I',sb)
            require((magic,ident,master,count) == (0x43465649,0x20000,32,7), 'Fixed IVFC parameters')
            levels = []
            offset = 0
            for j in range(6):
                lo, size, exp, reserved = unpack('QQII',sb,16+24*j)
                require(lo == offset and size > 0 and exp == 14, 'IVFC contiguous level layout')
                if j < 5:
                    require(size%16384 == 0,'IVFC hash level alignment')
                if header_is_actual_public:
                    audit.zero(sb,16+24*j+20,16+24*j+24,'ivfc_level_reserved',label)
                levels.append((lo,size))
                offset += size
            last_offset, raw_size = levels[5]
            physical_last = raw_size + (16384-raw_size%16384)
            require(last_offset+physical_last == len(sec),'IVFC physical final extent')
            if header_is_actual_public:
                audit.zero(sb,0xA0,0xC0,'ivfc_header_reserved',label)
                audit.zero(sb,0xE0,len(sb),'romfs_superblock_reserved',label)
                audit.hashed(take(sec,*levels[0]),sb[0xC0:0xE0],'IVFC master hash')
            for j in range(5):
                parent_o, parent_size = levels[j]
                child_o, child_size = levels[j+1]
                if j == 4:
                    child_size = physical_last
                require(child_size%16384 == 0,'IVFC physical child alignment')
                useful = child_size//16384*32
                require(useful <= parent_size, 'IVFC digest capacity')
                for k in range(child_size//16384):
                    audit.hashed(take(sec,child_o+k*16384,16384),take(sec,parent_o+k*32,32),'IVFC block digest')
                audit.zero(sec,parent_o+useful,parent_o+parent_size,'ivfc_hash_level_tail',label+'/level'+str(j))
            audit.zero(sec,last_offset+raw_size,len(sec),'romfs_physical_tail',label)
            check_romfs(take(sec,last_offset,raw_size),audit,label)
        else:
            raise LayoutError('Unexpected section format')
    require(section_count > 0 and cursor == len(data), 'NCA unexplained trailing extent')
    return audit.report()


def verify_nsp(data, headers_by_name, *, header_is_actual_public=True):
    """Caller supplies public decoded headers, keyed by actual outer entry names."""
    audit = Audit()
    try:
        files = parse_pfs(data,audit,'NSP')
        require(len(files) == 3 and set(files) == set(headers_by_name),'Three known NCA layouts required')
        types = []
        for name, nca in files.items():
            require(name.endswith('.nca') and name[:32] == digest(nca).hex()[:32], 'NCA name/content digest')
            head = headers_by_name[name]
            typ = head[0x205]
            types.append(typ)
            label = {0:'Program',1:'Meta',2:'Control'}.get(typ,'Unknown')
            verify_nca(nca,head,header_is_actual_public=header_is_actual_public,context=label,audit=audit)
        require(sorted(types) == [0,1,2], 'Expected Program/Meta/Control')
        out = audit.report()
        out['structure_pass'] = True
        out['pass'] = out['padding_all_zero']
    except (LayoutError,struct.error,IndexError) as err:
        out = audit.report()
        out.update(structure_pass=False,pass_=False,error=str(err))
        out['pass'] = out.pop('pass_')
    out.update(nsp_sha256=digest(data).hex(),nsp_bytes=len(data),
               actual_encrypted_header_fields_checked=header_is_actual_public,
               layout_source='decrypted public test header' if header_is_actual_public else 'public reference geometry only',
               does_not_establish=['Device launch','Origin of nonzero padding','Signature authenticity or payload identity'])
    return out
