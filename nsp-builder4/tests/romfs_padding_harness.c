#include "guard.h"
#include "vendor/romfs.h"
#include "vendor/filepath.h"
#include <stdio.h>
int main(int argc,char **argv) {
    if(argc!=3)return 2;
    pack_error=0;
    if(setjmp(pack_jump)){pack_cleanup();printf("STOP %d clean=%d\n",pack_error,pack_is_clean());return pack_error;}
    filepath_t in,out;filepath_init(&in);filepath_set(&in,argv[1]);filepath_init(&out);filepath_set(&out,argv[2]);
    uint64_t size=0;romfs_build(&in,&out,&size);pack_cleanup();printf("OK size=%llu clean=%d\n",(unsigned long long)size,pack_is_clean());return pack_is_clean()?0:99;
}
