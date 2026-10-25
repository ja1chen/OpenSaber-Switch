#include "pack.h"
#include "guard.h"
#include "vendor/settings.h"
#include "vendor/nca.h"
#include "vendor/cnmt.h"
#include "vendor/npdm.h"
#include "vendor/nacp.h"
#include "vendor/pfs0.h"
#include "vendor/sha.h"
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include "payload_manifest.h"
#include "release_config.h"
static hbp_settings_t settings;
static cnmt_ctx_t metadata;
static char pathbuf[1024];
static unsigned char io[1024*1024];
static void join(char *dst,const char *root,const char *tail) {if(snprintf(dst,1024,"%s/%s",root,tail)>=1024)pack_abort(40);}
static void directory(const char *p) {errno=0;if(mkdir(p,0700)){int e=errno;pack_path_error("mkdir",p,NULL,e);pack_abort(41);}}
static void configure(filepath_t *p,const char *work,const char *tail) {join(pathbuf,work,tail);directory(pathbuf);filepath_init(p);filepath_set(p,pathbuf);}
static void copy_verified(const char *src,const char *dst,const Payload *item) {
    struct stat st;errno=0;if(lstat(src,&st)){int e=errno;pack_path_error("stat",src,NULL,e);pack_abort(42);}if(!S_ISREG(st.st_mode)||(uint64_t)st.st_size!=item->size)pack_abort(42);
    FILE *in=pack_fopen(src,"rb"),*out=pack_fopen(dst,"wb");
    sha_ctx_t *sha=new_sha_ctx(HASH_TYPE_SHA256,0);uint64_t remain=item->size;
    while(remain) {size_t n=remain<sizeof(io)?remain:sizeof(io);pack_fread(io,1,n,in);sha_update(sha,io,n);pack_fwrite(io,1,n,out);remain-=n;}
    unsigned char digest[32];sha_get_hash(sha,digest);free_sha_ctx(sha);pack_fclose(in);pack_fclose(out);
    if(memcmp(digest,item->sha,32))pack_abort(43);
}
static void validate_outer(const char *file) {
    FILE *f=pack_fopen(file,"rb");unsigned char h[16],table[72],names[512];
    pack_fread(h,1,16,f);uint32_t count,ns;memcpy(&count,h+4,4);memcpy(&ns,h+8,4);
    if(memcmp(h,"PFS0",4)||count!=3||!ns||ns>512)pack_abort(50);
    pack_fread(table,1,72,f);pack_fread(names,1,ns,f);uint64_t base=88+ns;
    pack_fseek(f,0,SEEK_END);uint64_t size=pack_ftell(f),cursor=0;int meta=0;
    for(int i=0;i<3;i++) {
        uint64_t off,len;uint32_t name,reserved;memcpy(&off,table+i*24,8);memcpy(&len,table+i*24+8,8);memcpy(&name,table+i*24+16,4);memcpy(&reserved,table+i*24+20,4);
        if(off!=cursor||!len||base>size||off>size-base||len>size-base-off||name>=ns||reserved)pack_abort(51);
        const char *s=(char*)names+name;size_t max=ns-name,sl=strnlen(s,max);
        if(sl==max||!(sl==36||sl==41)||strcmp(s+32,sl==36?".nca":".cnmt.nca"))pack_abort(52);
        meta+=(sl==41);for(int j=0;j<32;j++)if(!((s[j]>='0'&&s[j]<='9')||(s[j]>='a'&&s[j]<='f')))pack_abort(53);
        pack_fseek(f,base+off,SEEK_SET);sha_ctx_t *sha=new_sha_ctx(HASH_TYPE_SHA256,0);uint64_t r=len;
        while(r){size_t n=r<sizeof(io)?r:sizeof(io);pack_fread(io,1,n,f);sha_update(sha,io,n);r-=n;}
        unsigned char d[32];char hex[33];sha_get_hash(sha,d);free_sha_ctx(sha);for(int j=0;j<16;j++)snprintf(hex+j*2,3,"%02x",d[j]);if(memcmp(hex,s,32))pack_abort(54);cursor+=len;
    }
    if(meta!=1||base+cursor!=size)pack_abort(55);pack_fclose(f);
}
int saber_pack(const char *inputs,const char *work,unsigned char header[32],int public_test,int (*tick)(void),int (*commit)(int)) {
    pack_diagnostic_roots(inputs,work);
    pack_tick=tick;pack_error=0;memset(&settings,0,sizeof(settings));memset(&metadata,0,sizeof(metadata));
    if(setjmp(pack_jump)) {pack_wipe(&settings,sizeof(settings));pack_wipe(io,sizeof(io));pack_cleanup();pack_tick=NULL;pack_diagnostic_roots(NULL,NULL);return pack_error;}
    memcpy(settings.keyset.header_key,header,32);pack_wipe(header,32);
    directory(work);configure(&settings.temp_dir,work,"temp");configure(&settings.nca_dir,work,"nca");configure(&settings.nsp_dir,work,"out");configure(&settings.backup_dir,work,"backup");
    configure(&settings.exefs_dir,work,"exefs");configure(&settings.romfs_dir,work,"romfs");configure(&settings.control_romfs_dir,work,"control");
    for(size_t i=0;i<PAYLOAD_COUNT;i++){char src[1024],dst[1024];join(src,inputs,payload[i].path);join(dst,work,payload[i].path);copy_verified(src,dst,&payload[i]);}
    settings.keygeneration=1;settings.sdk_version=0x000C1100;settings.plaintext=1;settings.nologo=1;settings.nopatchnacplogo=1;
    settings.keyareakey=pack_calloc(1,16);
    puts("Inputs verified. Creating native application contents...");npdm_process(&settings,&metadata);nacp_process(&settings);
    nca_create_program(&settings,&metadata);nca_create_control(&settings,&metadata);nca_create_meta(&settings,&metadata);
    /* Header encryption is finished. No later operation needs this material. */
    pack_wipe(settings.keyset.header_key,32);
    filepath_t output;filepath_init(&output);join(pathbuf,work,"out/result.partial");filepath_set(&output,pathbuf);uint64_t size=0;if(pfs0_build(&settings.nca_dir,&output,&size))pack_abort(58);
    validate_outer(pathbuf);
    char final[1024];join(final,work,public_test?"out/NONINSTALLABLE-PUBLIC-TEST.nsp":"out/" SABER_NSP_FILENAME);
    struct stat st;if(lstat(final,&st)==0||errno!=ENOENT)pack_abort(56);
    if(commit && commit(1))pack_abort(60);
    errno=0;if(rename(pathbuf,final)){int e=errno;pack_path_error("publish-rename",pathbuf,NULL,e);pack_abort(57);}
    if(commit && commit(2)) {
        /* Best-effort rollback, not a claim of FAT/power-loss atomicity. */
        errno=0;if(rename(final,pathbuf)){int e=errno;pack_path_error("rollback-rename",final,NULL,e);pack_abort(61);}
        if(commit)commit(3);
        pack_abort(60);
    }
    pack_wipe(&settings,sizeof(settings));pack_wipe(io,sizeof(io));pack_cleanup();pack_tick=NULL;pack_diagnostic_roots(NULL,NULL);return 0;
}
