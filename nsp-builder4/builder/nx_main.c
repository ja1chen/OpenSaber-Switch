#include <switch.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <errno.h>
#include "pack.h"
#include "release_config.h"
static PadState pad;
static uint64_t last_tick;
static int commit_sd(int phase) {(void)phase;return R_FAILED(fsdevCommitDevice("sdmc"));}
int mbedtls_hardware_poll(void *data,unsigned char *output,size_t len,size_t *olen) {
    (void)data;*olen=0;Result rc=csrngGetRandomBytes(output,len);if(R_FAILED(rc))return -1;*olen=len;return 0;
}
static int tick(void) {
    uint64_t now=armGetSystemTick();if(now-last_tick<armNsToTicks(50000000))return 0;last_tick=now;
    consoleUpdate(NULL);if(!appletMainLoop())return 1;padUpdate(&pad);
    return (padGetButtonsDown(&pad)&HidNpadButton_B)!=0;
}
/* Public derivation sources, not derived keys. Same standard service route as
 * TooTallNate switch-nsp-forwarder 61edd504 / src/prod-keys.ts.
 * No key file fallback, console identity, network, installation or key logging. */
static Result header_in_ram(unsigned char header[32]) {
    static const unsigned char source_kek[16]={0x1f,0x12,0x91,0x3a,0x4a,0xcb,0xf0,0x0d,0x4c,0xde,0x3a,0xf6,0xd5,0x23,0x88,0x2a};
    static const unsigned char source_key[32]={0x5a,0x3e,0xd8,0x4f,0xde,0xc0,0xd8,0x26,0x31,0xf7,0xe2,0x5d,0x19,0x7b,0xf5,0xd0,0x1c,0x9b,0x7b,0xfa,0xf6,0x28,0x18,0x3d,0x71,0xf6,0x4d,0x73,0xf1,0x50,0xb9,0xd2};
    unsigned char sealed[16]={0};Result rc=splCryptoInitialize();if(R_FAILED(rc))return rc;
    rc=splCryptoGenerateAesKek(source_kek,0,0,sealed);
    if(R_SUCCEEDED(rc))rc=splCryptoGenerateAesKey(sealed,source_key,header);
    if(R_SUCCEEDED(rc))rc=splCryptoGenerateAesKey(sealed,source_key+16,header+16);
    pack_wipe(sealed,sizeof(sealed));splCryptoExit();if(R_FAILED(rc))pack_wipe(header,32);return rc;
}
int main(int argc,char **argv) {
    (void)argc;(void)argv;consoleInit(NULL);padConfigureInput(1,HidNpadStyleSet_NpadStandard);padInitializeDefault(&pad);
    puts("Open Saber " SABER_BUILDER_VERSION " - OFFLINE NATIVE NSP BUILDER\n\nThis is a builder, not the game or an installer.\nEngine + game assets will be INSIDE the NSP.\nNo prod.keys file, accounts, network or install calls.\n\nRequires CFW-compatible installation separately.\nHOME launch with this payload remains unverified.\nKeep at least 512 MiB free on SD. Do not power off.\nB cancels; partial staging is not an installable result.\n");
    Result rc=0;bool mounted=false;bool ready=true;
    if(appletGetAppletType()!=AppletType_Application){puts("Run from full application-mode hbmenu, not Album.\nNo files were created. B exits.");ready=false;}
    if(ready){rc=romfsInit();mounted=R_SUCCEEDED(rc);if(!mounted){printf("Embedded payload mount failed: %08x\n",rc);ready=false;}}
    if(ready)puts("A: create NSP on SD. B: exit without creating files.");
    bool done=false,armed=false;
    while(appletMainLoop()) {
        padUpdate(&pad);u64 down=padGetButtonsDown(&pad);
        /* Launching hbmenu with A held must not automatically start packing. */
        if(!armed){if(!(padGetButtons(&pad)&(HidNpadButton_A|HidNpadButton_B)))armed=true;consoleUpdate(NULL);continue;}
        if(down&HidNpadButton_B)break;
        if(ready&&!done&&(down&HidNpadButton_A)) {
            done=true;s64 free_bytes=0;FsFileSystem *sd=fsdevGetDeviceFileSystem("sdmc");
            rc=sd?fsFsGetFreeSpace(sd,"/",&free_bytes):MAKERESULT(Module_Libnx,LibnxError_NotFound);
            if(R_FAILED(rc)||free_bytes<512LL*1024*1024){puts("Cannot verify 512 MiB free space. No output created. B exits.");continue;}
            const char *parent="sdmc:/switch/open-saber-nsp";
            struct stat st;if(mkdir(parent,0700)&&!(errno==EEXIST&&!lstat(parent,&st)&&S_ISDIR(st.st_mode))){puts("Cannot create output directory. B exits.");continue;}
            char work[256];snprintf(work,sizeof(work),"%s/build-%016llx",parent,(unsigned long long)armGetSystemTick());
            unsigned char header[32]={0};rc=header_in_ram(header);
            if(R_FAILED(rc)){printf("SPL service operation failed: %08x. No fallback key files.\nB exits.\n",rc);pack_wipe(header,32);continue;}
            rc=csrngInitialize();if(R_FAILED(rc)){pack_wipe(header,32);printf("Random service failed: %08x. B exits.\n",rc);continue;}
            puts("Building. B cooperatively cancels at the next I/O checkpoint.");consoleUpdate(NULL);
            int result=saber_pack("romfs:/payload",work,header,0,tick,commit_sd);pack_wipe(header,32);
            csrngExit();
            if(result)printf("\nBuild stopped (%d). Do NOT use ANY output from this run,\neven if a .nsp name remains after a storage failure.\nStaging: %s\nB exits.\n",result,work);
            else printf("\nNSP written and outer hashes verified:\n%s/out/" SABER_NSP_FILENAME "\n\nNo installation performed. Native launch remains untested.\nB exits.\n",work);
        }
        consoleUpdate(NULL);
    }
    if(mounted)romfsExit();consoleExit(NULL);return 0;
}
