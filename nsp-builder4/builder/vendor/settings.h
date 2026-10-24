#ifndef HACBREWPACK_SETTINGS_H
#define HACBREWPACK_SETTINGS_H

#include <stdio.h>
#include <stdint.h>
#include "types.h"
#include "filepath.h"

typedef struct { unsigned char header_key[32]; unsigned char key_area_keys[32][3][16]; } hbp_keyset_t;

typedef struct
{
    hbp_keyset_t keyset;
    filepath_t temp_dir;
    filepath_t nca_dir;
    filepath_t nsp_dir;
    filepath_t backup_dir;
    filepath_t exefs_dir;
    filepath_t romfs_dir;
    filepath_t logo_dir;
    filepath_t control_romfs_dir;
    filepath_t htmldoc_romfs_dir;
    filepath_t legalinfo_romfs_dir;
    uint8_t noromfs;
    uint8_t nologo;
    uint8_t plaintext;
    uint8_t keepncadir;
    uint8_t nopatchnacplogo;
    uint8_t nosignncasig2;
    uint64_t title_id;
    char titlename[0x200];
    char titlepublisher[0x200];
    unsigned char *keyareakey;
    int keygeneration;
    union {
        uint32_t sdk_version; /* What SDK was this built with? */
        struct
        {
            uint8_t sdk_revision;
            uint8_t sdk_micro;
            uint8_t sdk_minor;
            uint8_t sdk_major;
        };
    };
} hbp_settings_t;

#endif
