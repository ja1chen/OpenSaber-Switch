#include "pack.h"
#include "guard.h"
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
static int test_tick(void) {static unsigned calls;const char *n=getenv("SABER_PUBLIC_CANCEL_TICK");return n && ++calls==(unsigned)strtoul(n,NULL,10);}
static int test_commit(int phase) {const char *n=getenv("SABER_PUBLIC_FAIL_COMMIT");return n && phase==atoi(n);}
int main(int argc,char **argv) {
    struct rlimit limit={0,0};if(setrlimit(RLIMIT_CORE,&limit))return 2;
    if(argc!=3){puts("Usage: public-test INPUTS NEW_WORK_DIRECTORY. Only built-in public bytes; no key files accepted.");return 2;}
    unsigned char header[32];for(int i=0;i<32;i++)header[i]=i;
    int rc=saber_pack(argv[1],argv[2],header,1,test_tick,test_commit);pack_wipe(header,32);
    printf("PUBLIC TEST RESULT %d. Tracked memory/handles cleared: %s. Not an installable artifact.\n",rc,pack_is_clean()?"yes":"NO");return pack_is_clean()?rc:99;
}
